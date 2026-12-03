// lib/src/features/authentication/data/nfc/passive_auth_service.dart

import 'dart:typed_data';
import 'package:qrypta/src/core/error/app_failure.dart';
import 'package:qrypta/src/features/authentication/data/nfc/csca_trust_store.dart';
import 'package:qrypta/src/features/authentication/data/nfc/sod_parser.dart';
import 'package:qrypta/src/features/authentication/data/nfc/x509_crypto_helper.dart';
import 'package:qrypta/src/features/authentication/domain/models/nfc_passport_models.dart';

/// Mesin verifikasi kriptografis Passive Authentication (PA) nyata sesuai ICAO Doc 9303 Part 10
/// (Phase 8.2 & Fase 3 [K-4]: RSA PKCS#1 v1.5, RSA-PSS, ECDSA NIST/Brainpool, & CSCA drop-in).
class PassiveAuthService {
  final CscaTrustStore _cscaTrustStore;

  PassiveAuthService({CscaTrustStore? trustStore})
      : _cscaTrustStore = trustStore ?? CscaTrustStore();

  CscaTrustStore get trustStore => _cscaTrustStore;

  /// Versi asynchronous yang memuat aset CSCA dari `assets/certs/csca/` sebelum memverifikasi rantai PA.
  Future<PassiveAuthResult> verifyPassiveAuthenticationAsync({
    required Uint8List rawSod,
    required Map<int, Uint8List> dataGroups,
    required String issuingCountry,
    DateTime? referenceTime,
  }) async {
    await _cscaTrustStore.ensureLoaded();
    return verifyPassiveAuthentication(
      rawSod: rawSod,
      dataGroups: dataGroups,
      issuingCountry: issuingCountry,
      referenceTime: referenceTime,
    );
  }

  /// Menjalankan 5 tahap verifikasi kriptografis Passive Authentication:
  /// 1. Parse ASN.1 DER EF.SOD CMS SignedData
  /// 2. Verifikasi Hash(eContent) == signedAttrs.messageDigest
  /// 3. Verifikasi hash seluruh Data Group (DG1, DG2, dst.) terhadap LDSSecurityObject
  /// 4. Verifikasi masa berlaku DSC & tanda tangan digital SOD atas DER(SET(signedAttrs)) via SPKI DSC
  /// 5. Verifikasi rantai tanda tangan CSCA -> DSC terhadap CSCA Trust Store (jujur `UNVERIFIED_NO_TRUST_ANCHOR` bila CSCA belum tersedia)
  PassiveAuthResult verifyPassiveAuthentication({
    required Uint8List rawSod,
    required Map<int, Uint8List> dataGroups,
    required String issuingCountry,
    DateTime? referenceTime,
  }) {
    final cleanCountry = X509CryptoHelper.normalizeIcaoCountryCode(issuingCountry);

    if (rawSod.isEmpty) {
      return PassiveAuthResult(
        isValid: false,
        status: PassiveAuthStatus.parseError,
        reasons: const ['EF.SOD binary data is empty'],
        issuingCountry: cleanCountry,
        dscSubject: 'Unknown',
        dscIssuer: 'Unknown',
        dscSerial: '00',
        hashAlgorithm: 'Unknown',
        signatureAlgorithm: 'Unknown',
        dgHashesMatched: const {},
      );
    }

    try {
      // 1. Parse struktur ASN.1 EF.SOD
      final parsedSod = SodParser.parse(rawSod);
      final dsc = parsedSod.dscCertificate;
      final List<String> reasons = [];
      final Map<int, bool> dgHashesMatched = {};
      final sigAlgoLabel = X509CryptoHelper.digestOidToName(parsedSod.signatureAlgorithmOid);

      // 2. Verifikasi integritas eContent: Hash(eContent) == signedAttrs.messageDigest
      if (parsedSod.expectedEContentDigest.isEmpty) {
        return _buildFailure(
          status: PassiveAuthStatus.parseError,
          reasons: ['Atribut messageDigest tidak ditemukan dalam signedAttrs EF.SOD'],
          country: cleanCountry,
          parsedSod: parsedSod,
          sigAlgoLabel: sigAlgoLabel,
          dgHashesMatched: dgHashesMatched,
        );
      }

      final calculatedEContentDigest = X509CryptoHelper.computeDigest(
        parsedSod.rawEContent,
        parsedSod.signerDigestAlgorithmOid.isNotEmpty
            ? parsedSod.signerDigestAlgorithmOid
            : parsedSod.ldsHashAlgorithmOid,
      );
      if (!_areByteArraysEqual(calculatedEContentDigest, parsedSod.expectedEContentDigest)) {
        reasons.add(
          'Integritas eContent terlanggar: hash LDSSecurityObject tidak cocok dengan messageDigest signedAttrs',
        );
        return _buildFailure(
          status: PassiveAuthStatus.hashMismatch,
          reasons: reasons,
          country: cleanCountry,
          parsedSod: parsedSod,
          sigAlgoLabel: sigAlgoLabel,
          dgHashesMatched: dgHashesMatched,
        );
      }

      // 3. Verifikasi hash seluruh Data Group (DG1, DG2, dst.) terhadap LDSSecurityObject
      bool allDgMatched = true;
      for (final entry in dataGroups.entries) {
        final dgNum = entry.key;
        final dgBytes = entry.value;
        final expectedHash = parsedSod.dataGroupHashes[dgNum];

        if (expectedHash == null) {
          reasons.add('Data Group $dgNum tidak tercantum dalam LDSSecurityObject chip');
          dgHashesMatched[dgNum] = false;
          allDgMatched = false;
          continue;
        }

        final calculatedHash = X509CryptoHelper.computeDigest(
          dgBytes,
          parsedSod.ldsHashAlgorithmOid,
        );
        final matches = _areByteArraysEqual(calculatedHash, expectedHash);
        dgHashesMatched[dgNum] = matches;
        if (!matches) {
          reasons.add(
            'Hash Data Group $dgNum tidak cocok dengan SOD (indikasi manipulasi chip paspor)',
          );
          allDgMatched = false;
        }
      }

      if (!allDgMatched) {
        return _buildFailure(
          status: PassiveAuthStatus.hashMismatch,
          reasons: reasons,
          country: cleanCountry,
          parsedSod: parsedSod,
          sigAlgoLabel: sigAlgoLabel,
          dgHashesMatched: dgHashesMatched,
        );
      }

      // 4A. Verifikasi masa berlaku sertifikat DSC
      final checkTime = (referenceTime ?? DateTime.now()).toUtc();
      if (dsc.isExpired(checkTime)) {
        reasons.add('Sertifikat Document Signer (DSC) telah kedaluwarsa (${dsc.notAfter.toIso8601String()})');
        return _buildFailure(
          status: PassiveAuthStatus.expiredDsc,
          reasons: reasons,
          country: cleanCountry,
          parsedSod: parsedSod,
          sigAlgoLabel: sigAlgoLabel,
          dgHashesMatched: dgHashesMatched,
        );
      }

      // 4B. Verifikasi tanda tangan digital SOD atas DER(SET(signedAttrs)) dengan SPKI DSC
      if (parsedSod.signatureBytes.isEmpty ||
          parsedSod.rawSignedAttrs.isEmpty ||
          dsc.subjectPublicKey == null ||
          dsc.subjectPublicKey!.isEmpty) {
        reasons.add('Tanda tangan digital SOD atau kunci publik DSC kosong/tidak lengkap');
        return _buildFailure(
          status: PassiveAuthStatus.signatureInvalid,
          reasons: reasons,
          country: cleanCountry,
          parsedSod: parsedSod,
          sigAlgoLabel: sigAlgoLabel,
          dgHashesMatched: dgHashesMatched,
        );
      }

      bool sodSignatureVerified = false;
      try {
        sodSignatureVerified = X509CryptoHelper.verifySignature(
          dataBytes: parsedSod.rawSignedAttrs,
          signatureBytes: parsedSod.signatureBytes,
          signatureAlgorithmOid: parsedSod.signatureAlgorithmOid,
          subjectPublicKeyInfoBytes: dsc.subjectPublicKey!,
          pssParams: parsedSod.signaturePssParams,
          fallbackDigestAlgorithmOid: parsedSod.signerDigestAlgorithmOid,
        );
      } on Object catch (e) {
        reasons.add('Tanda tangan digital SOD gagal diverifikasi secara kriptografis: $e');
        return _buildFailure(
          status: PassiveAuthStatus.signatureInvalid,
          reasons: reasons,
          country: cleanCountry,
          parsedSod: parsedSod,
          sigAlgoLabel: sigAlgoLabel,
          dgHashesMatched: dgHashesMatched,
        );
      }

      if (!sodSignatureVerified) {
        reasons.add('Tanda tangan digital SOD tidak valid terhadap kunci publik Document Signer (DSC)');
        return _buildFailure(
          status: PassiveAuthStatus.signatureInvalid,
          reasons: reasons,
          country: cleanCountry,
          parsedSod: parsedSod,
          sigAlgoLabel: sigAlgoLabel,
          dgHashesMatched: dgHashesMatched,
        );
      }

      reasons.add('Hash Data Group (${dataGroups.keys.join(", ")}) cocok dengan LDSSecurityObject');
      reasons.add('Tanda tangan digital EF.SOD valid ($sigAlgoLabel) terhadap SPKI DSC');

      // 5. Verifikasi Rantai DSC -> Root CSCA pada Trust Store
      final candidates = _cscaTrustStore.getTrustAnchors(cleanCountry);
      if (candidates.isEmpty) {
        reasons.add(
          'Root CSCA negara $cleanCountry tidak ditemukan di local trust store (UNVERIFIED_NO_TRUST_ANCHOR)',
        );
        return PassiveAuthResult(
          isValid: true, // Integritas chip & tanda tangan DSC sah secara matematis
          status: PassiveAuthStatus.unverifiedNoTrustAnchor,
          reasons: reasons,
          issuingCountry: cleanCountry,
          dscSubject: dsc.subject,
          dscIssuer: dsc.issuer,
          dscSerial: dsc.serialNumber,
          hashAlgorithm: parsedSod.ldsHashAlgorithmName,
          signatureAlgorithm: sigAlgoLabel,
          dgHashesMatched: dgHashesMatched,
          cscaCountry: null,
        );
      }

      CscaCertificate? matchedCsca;
      bool sawCryptoMatchButExpiredCsca = false;

      for (final csca in candidates) {
        final cscaSpki = csca.rawPublicKey;
        if (cscaSpki == null || cscaSpki.isEmpty) continue;

        bool dscSignedByCsca = false;
        try {
          dscSignedByCsca = X509CryptoHelper.verifySignature(
            dataBytes: dsc.rawTbsCertificate,
            signatureBytes: dsc.certSignatureBytes,
            signatureAlgorithmOid: dsc.signatureAlgorithmOid,
            subjectPublicKeyInfoBytes: cscaSpki,
            pssParams: dsc.signaturePssParams,
          );
        } on Object {
          dscSignedByCsca = false;
        }

        if (dscSignedByCsca) {
          if (csca.isValidAt(checkTime)) {
            matchedCsca = csca;
            break;
          } else {
            sawCryptoMatchButExpiredCsca = true;
          }
        }
      }

      if (matchedCsca == null) {
        reasons.add(
          sawCryptoMatchButExpiredCsca
              ? 'Sertifikat CSCA $cleanCountry yang menandatangani DSC sudah kedaluwarsa'
              : 'Tanda tangan sertifikat DSC tidak cocok dengan seluruh kandidat CSCA negara $cleanCountry',
        );
        return _buildFailure(
          status: PassiveAuthStatus.signatureInvalid,
          reasons: reasons,
          country: cleanCountry,
          parsedSod: parsedSod,
          sigAlgoLabel: sigAlgoLabel,
          dgHashesMatched: dgHashesMatched,
        );
      }

      reasons.add(
        'Rantai sertifikat DSC terverifikasi secara kriptografis oleh ${matchedCsca.authorityName} (${matchedCsca.countryName})',
      );

      return PassiveAuthResult(
        isValid: true,
        status: PassiveAuthStatus.genuine,
        reasons: reasons,
        issuingCountry: cleanCountry,
        dscSubject: dsc.subject,
        dscIssuer: dsc.issuer,
        dscSerial: dsc.serialNumber,
        hashAlgorithm: parsedSod.ldsHashAlgorithmName,
        signatureAlgorithm: sigAlgoLabel,
        dgHashesMatched: dgHashesMatched,
        cscaCountry: matchedCsca.countryName,
      );
    } on Object catch (e) {
      if (e is AppFailure) rethrow;
      return PassiveAuthResult(
        isValid: false,
        status: PassiveAuthStatus.parseError,
        reasons: ['Kesalahan parsing Passive Authentication: $e'],
        issuingCountry: cleanCountry,
        dscSubject: 'Unknown',
        dscIssuer: 'Unknown',
        dscSerial: '00',
        hashAlgorithm: 'Unknown',
        signatureAlgorithm: 'Unknown',
        dgHashesMatched: const {},
      );
    }
  }

  static PassiveAuthResult _buildFailure({
    required PassiveAuthStatus status,
    required List<String> reasons,
    required String country,
    required ParsedSod parsedSod,
    required String sigAlgoLabel,
    required Map<int, bool> dgHashesMatched,
  }) {
    return PassiveAuthResult(
      isValid: false,
      status: status,
      reasons: reasons,
      issuingCountry: country,
      dscSubject: parsedSod.dscCertificate.subject,
      dscIssuer: parsedSod.dscCertificate.issuer,
      dscSerial: parsedSod.dscCertificate.serialNumber,
      hashAlgorithm: parsedSod.ldsHashAlgorithmName,
      signatureAlgorithm: sigAlgoLabel,
      dgHashesMatched: dgHashesMatched,
    );
  }

  static bool _areByteArraysEqual(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
