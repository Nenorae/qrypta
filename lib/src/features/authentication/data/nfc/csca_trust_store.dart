// lib/src/features/authentication/data/nfc/csca_trust_store.dart

import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:qrypta/src/core/error/app_failure.dart';
import 'package:qrypta/src/features/authentication/data/nfc/x509_crypto_helper.dart';

/// Metadata sertifikat akar CSCA (Country Signing Certification Authority) dari Master List ICAO PKD.
class CscaCertificate {
  final String countryCode;
  final String countryName;
  final String authorityName;
  final String thumbprintSha256;
  final DateTime notBefore;
  final DateTime notAfter;
  final Uint8List? rawPublicKey;
  final String? subjectDn;

  const CscaCertificate({
    required this.countryCode,
    required this.countryName,
    required this.authorityName,
    required this.thumbprintSha256,
    required this.notBefore,
    required this.notAfter,
    this.rawPublicKey,
    this.subjectDn,
  });

  bool isValidAt(DateTime date) {
    final target = date.toUtc();
    return !target.isBefore(notBefore.toUtc()) && !target.isAfter(notAfter.toUtc());
  }
}

/// Trust Store CSCA ICAO Doc 9303 berbasis sertifikat X.509 nyata (.der/.cer/.crt/.pem)
/// dari folder asset drop-in (`assets/certs/csca/`) maupun registrasi programatik (Phase 8.2 & Fase 3 [K-4]).
///
/// Tidak menyimpan sertifikat placeholder palsu: bila folder CSCA kosong atau negara tidak ada,
/// [PassiveAuthService] secara jujur melaporkan `UNVERIFIED_NO_TRUST_ANCHOR`.
class CscaTrustStore {
  static const String cscaAssetPrefix = 'assets/certs/csca/';
  static const List<String> supportedExtensions = ['.der', '.cer', '.crt', '.pem'];

  final Map<String, List<CscaCertificate>> _certificatesByCountry = {};
  bool _assetsLoaded = false;

  CscaTrustStore({Iterable<CscaCertificate>? initialCertificates}) {
    if (initialCertificates != null) {
      for (final cert in initialCertificates) {
        registerCscaCertificate(cert);
      }
    }
  }

  /// Jumlah total sertifikat CSCA ber-trust anchor yang saat ini termuat.
  int get totalCertificates =>
      _certificatesByCountry.values.fold(0, (sum, list) => sum + list.length);

  /// Memastikan sertifikat CSCA drop-in dari `assets/certs/csca/` sudah dimuat (idempoten).
  Future<void> ensureLoaded([AssetBundle? bundle]) async {
    if (_assetsLoaded) return;
    await loadFromAssetBundle(bundle);
  }

  /// Memindai dan memuat seluruh file `.der`, `.cer`, `.crt`, dan `.pem` di `assets/certs/csca/`.
  Future<int> loadFromAssetBundle([AssetBundle? bundle, bool forceReload = false]) async {
    if (_assetsLoaded && !forceReload) {
      return 0;
    }

    final effectiveBundle = bundle ?? rootBundle;
    final AssetManifest manifest;
    try {
      manifest = await AssetManifest.loadFromAssetBundle(effectiveBundle);
    } on FlutterError catch (e) {
      // Pada unit test terisolasi yang tidak menyediakan AssetManifest, tandai selesai tanpa crash.
      if (e.message.contains('AssetManifest')) {
        _assetsLoaded = true;
        return 0;
      }
      rethrow;
    }

    final certPaths = manifest.listAssets().where((path) {
      if (!path.startsWith(cscaAssetPrefix)) return false;
      final lower = path.toLowerCase();
      return supportedExtensions.any(lower.endsWith);
    }).toList()
      ..sort();

    int loadedCount = 0;
    for (final path in certPaths) {
      final lower = path.toLowerCase();
      if (lower.endsWith('.pem')) {
        final pemContent = await effectiveBundle.loadString(path);
        loadedCount += loadFromPemString(pemContent);
      } else {
        final data = await effectiveBundle.load(path);
        final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
        loadFromDerBytes(bytes);
        loadedCount += 1;
      }
    }

    _assetsLoaded = true;
    return loadedCount;
  }

  /// Mem-parsing satu atau lebih blok `-----BEGIN CERTIFICATE-----` dari file `.pem`.
  /// Menolak keras (`ValidationFailure`) bila memuat label `PRIVATE KEY` (Golden Rule R9).
  int loadFromPemString(String pemContent, {String? countryCodeOverride}) {
    if (pemContent.toUpperCase().contains('PRIVATE KEY')) {
      throw const ValidationFailure(
        'File PEM CSCA ditolak karena mengandung PRIVATE KEY (dilarang keras berada di client R9)',
      );
    }

    final certPattern = RegExp(
      r'-----BEGIN CERTIFICATE-----([\s\S]*?)-----END CERTIFICATE-----',
      multiLine: true,
    );
    final matches = certPattern.allMatches(pemContent).toList();
    if (matches.isEmpty) {
      throw const ValidationFailure(
        'File PEM CSCA tidak memiliki blok -----BEGIN CERTIFICATE----- yang valid',
      );
    }

    int count = 0;
    for (final match in matches) {
      final b64 = (match.group(1) ?? '').replaceAll(RegExp(r'\s+'), '');
      if (b64.isEmpty) {
        throw const ValidationFailure('Blok CERTIFICATE Base64 dalam file PEM kosong');
      }
      final derBytes = base64Decode(b64);
      loadFromDerBytes(derBytes, countryCodeOverride: countryCodeOverride);
      count++;
    }
    return count;
  }

  /// Mem-parsing sertifikat X.509 DER mentah (`.der` / `.cer` / `.crt`) dan mendaftarkannya.
  CscaCertificate loadFromDerBytes(
    Uint8List derBytes, {
    String? countryCodeOverride,
  }) {
    final parsed = X509CryptoHelper.parseX509Certificate(derBytes);
    final rawCountry = countryCodeOverride ?? parsed.subjectCountry ?? '';
    final normalizedCode = X509CryptoHelper.normalizeIcaoCountryCode(rawCountry);
    if (normalizedCode.isEmpty) {
      throw const ValidationFailure(
        'Sertifikat CSCA X.509 tidak memiliki atribut Country (C=) pada Subject DN',
      );
    }

    final thumbprint = sha256
        .convert(derBytes)
        .bytes
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join()
        .toUpperCase();

    final cert = CscaCertificate(
      countryCode: normalizedCode,
      countryName: _countryDisplayName(normalizedCode, fallback: parsed.subjectCountry ?? normalizedCode),
      authorityName: parsed.subjectCommonName ?? parsed.subjectOrganization ?? parsed.subject,
      thumbprintSha256: thumbprint,
      notBefore: parsed.notBefore,
      notAfter: parsed.notAfter,
      rawPublicKey: parsed.subjectPublicKeyInfoBytes,
      subjectDn: parsed.subject,
    );

    registerCscaCertificate(cert);
    return cert;
  }

  /// Memeriksa apakah trust store memiliki minimal 1 CSCA untuk [countryCode] (ICAO alpha-3).
  bool hasTrustAnchor(String countryCode) {
    final list = _certificatesByCountry[X509CryptoHelper.normalizeIcaoCountryCode(countryCode)];
    return list != null && list.isNotEmpty;
  }

  /// Mengambil sertifikat CSCA utama untuk [countryCode] (kompatibilitas API tunggal).
  CscaCertificate? getTrustAnchor(String countryCode) {
    final list = getTrustAnchors(countryCode);
    return list.isEmpty ? null : list.first;
  }

  /// Mengambil seluruh kandidat sertifikat CSCA untuk [countryCode] (mendukung multi-generasi/rotasi).
  List<CscaCertificate> getTrustAnchors(String countryCode) {
    final list = _certificatesByCountry[X509CryptoHelper.normalizeIcaoCountryCode(countryCode)];
    if (list == null || list.isEmpty) return const [];
    return List.unmodifiable(list);
  }

  /// Mendaftarkan sertifikat CSCA secara programatik (tanpa duplikasi thumbprint SHA-256).
  void registerCscaCertificate(CscaCertificate cert) {
    final normalized = X509CryptoHelper.normalizeIcaoCountryCode(cert.countryCode);
    final existing = _certificatesByCountry.putIfAbsent(normalized, () => []);
    final dupIdx = existing.indexWhere(
      (c) => c.thumbprintSha256.toUpperCase() == cert.thumbprintSha256.toUpperCase(),
    );
    if (dupIdx >= 0) {
      existing[dupIdx] = cert;
    } else {
      existing.add(cert);
    }
  }

  static String _countryDisplayName(String icaoCode, {required String fallback}) {
    const names = {
      'IDN': 'Republic of Indonesia',
      'SGP': 'Republic of Singapore',
      'MYS': 'Malaysia',
      'AUS': 'Australia',
      'GBR': 'United Kingdom',
      'USA': 'United States of America',
      'DEU': 'Federal Republic of Germany',
      'JPN': 'Japan',
      'KOR': 'Republic of Korea',
      'UTO': 'Utopia (ICAO Specimen Authority)',
    };
    return names[icaoCode] ?? fallback;
  }
}
