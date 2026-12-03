// lib/src/features/authentication/data/nfc/x509_crypto_helper.dart

import 'dart:convert';
import 'dart:typed_data';
import 'package:crypto/crypto.dart' as dart_crypto;
import 'package:pointycastle/asn1.dart';
import 'package:pointycastle/export.dart';
import 'package:qrypta/src/core/error/app_failure.dart';

/// Parameter algoritma RSASSA-PSS hasil parsing AlgorithmIdentifier ASN.1 (RFC 4055).
class RsaPssParams {
  final String hashAlgorithmOid;
  final String mgfHashAlgorithmOid;
  final int saltLength;

  const RsaPssParams({
    required this.hashAlgorithmOid,
    required this.mgfHashAlgorithmOid,
    required this.saltLength,
  });
}

/// Hasil parsing sertifikat X.509 v1/v3 (dipakai untuk DSC di EF.SOD dan root CSCA).
class ParsedX509Certificate {
  final String subject;
  final String issuer;
  final String? subjectCountry;
  final String? subjectOrganization;
  final String? subjectCommonName;
  final String serialNumberHex;
  final DateTime notBefore;
  final DateTime notAfter;
  final Uint8List rawTbsCertificate;
  final String signatureAlgorithmOid;
  final RsaPssParams? signaturePssParams;
  final Uint8List signatureBytes;
  final Uint8List subjectPublicKeyInfoBytes;
  final Uint8List rawCertificateBytes;

  const ParsedX509Certificate({
    required this.subject,
    required this.issuer,
    this.subjectCountry,
    this.subjectOrganization,
    this.subjectCommonName,
    required this.serialNumberHex,
    required this.notBefore,
    required this.notAfter,
    required this.rawTbsCertificate,
    required this.signatureAlgorithmOid,
    this.signaturePssParams,
    required this.signatureBytes,
    required this.subjectPublicKeyInfoBytes,
    required this.rawCertificateBytes,
  });
}

/// Utilitas kriptografi X.509, SPKI, digest SHA-1..512, dan verifikasi tanda tangan
/// (RSA PKCS#1 v1.5, RSA-PSS, ECDSA NIST & Brainpool) sesuai ICAO Doc 9303 Part 10/11.
class X509CryptoHelper {
  // Hash OIDs
  static const String oidSha1 = '1.3.14.3.2.26';
  static const String oidSha224 = '2.16.840.1.101.3.4.2.4';
  static const String oidSha256 = '2.16.840.1.101.3.4.2.1';
  static const String oidSha384 = '2.16.840.1.101.3.4.2.2';
  static const String oidSha512 = '2.16.840.1.101.3.4.2.3';

  // RSA OIDs
  static const String oidRsaEncryption = '1.2.840.113549.1.1.1';
  static const String oidSha1WithRsa = '1.2.840.113549.1.1.5';
  static const String oidMgf1 = '1.2.840.113549.1.1.8';
  static const String oidRsassaPss = '1.2.840.113549.1.1.10';
  static const String oidSha256WithRsa = '1.2.840.113549.1.1.11';
  static const String oidSha384WithRsa = '1.2.840.113549.1.1.12';
  static const String oidSha512WithRsa = '1.2.840.113549.1.1.13';
  static const String oidSha224WithRsa = '1.2.840.113549.1.1.14';

  // ECDSA OIDs
  static const String oidEcPublicKey = '1.2.840.10045.2.1';
  static const String oidEcdsaWithSha1 = '1.2.840.10045.4.1';
  static const String oidEcdsaWithSha224 = '1.2.840.10045.4.3.1';
  static const String oidEcdsaWithSha256 = '1.2.840.10045.4.3.2';
  static const String oidEcdsaWithSha384 = '1.2.840.10045.4.3.3';
  static const String oidEcdsaWithSha512 = '1.2.840.10045.4.3.4';

  // Digest Identifier DER prefix hex for PointyCastle RSASigner
  static const Map<String, String> _rsaDigestPrefixes = {
    oidSha1: '06052b0e03021a',
    oidSha224: '0609608648016503040204',
    oidSha256: '0609608648016503040201',
    oidSha384: '0609608648016503040202',
    oidSha512: '0609608648016503040203',
  };

  /// Pemetaan kode negara ISO 3166-1 alpha-2 pada DN sertifikat X.509 -> ICAO 9303 alpha-3.
  static const Map<String, String> _alpha2ToAlpha3 = {
    'ID': 'IDN',
    'SG': 'SGP',
    'MY': 'MYS',
    'AU': 'AUS',
    'GB': 'GBR',
    'UK': 'GBR',
    'US': 'USA',
    'DE': 'DEU',
    'FR': 'FRA',
    'NL': 'NLD',
    'JP': 'JPN',
    'KR': 'KOR',
    'CN': 'CHN',
    'TH': 'THA',
    'VN': 'VNM',
    'PH': 'PHL',
    'IN': 'IND',
    'NZ': 'NZL',
    'CA': 'CAN',
    'IT': 'ITA',
    'ES': 'ESP',
    'CH': 'CHE',
    'SE': 'SWE',
    'NO': 'NOR',
    'DK': 'DNK',
    'AE': 'ARE',
    'SA': 'SAU',
    'TR': 'TUR',
    'BR': 'BRA',
    'UT': 'UTO',
  };

  static String normalizeIcaoCountryCode(String rawCode) {
    final upper = rawCode.trim().toUpperCase();
    if (upper.length == 2) {
      return _alpha2ToAlpha3[upper] ?? upper;
    }
    return upper;
  }

  /// Mengekstrak byte DER eksak sebuah [ASN1Object] (mengatasi bug slicing `_position` pada PointyCastle ASN1Parser).
  static Uint8List exactDerBytes(ASN1Object obj) {
    final encoded = obj.encodedBytes;
    if (encoded != null && encoded.isNotEmpty) {
      final totalLen = obj.totalEncodedByteLength;
      if (totalLen > 0 && encoded.length >= totalLen) {
        return Uint8List.fromList(encoded.sublist(0, totalLen));
      }
      return Uint8List.fromList(encoded);
    }
    return obj.encode();
  }

  /// Menghitung digest kriptografis berdasarkan OID SHA-1 / SHA-224 / SHA-256 / SHA-384 / SHA-512.
  static Uint8List computeDigest(Uint8List data, String hashAlgoOid) {
    switch (hashAlgoOid) {
      case oidSha1:
        return Uint8List.fromList(dart_crypto.sha1.convert(data).bytes);
      case oidSha224:
        return Uint8List.fromList(dart_crypto.sha224.convert(data).bytes);
      case oidSha256:
        return Uint8List.fromList(dart_crypto.sha256.convert(data).bytes);
      case oidSha384:
        return Uint8List.fromList(dart_crypto.sha384.convert(data).bytes);
      case oidSha512:
        return Uint8List.fromList(dart_crypto.sha512.convert(data).bytes);
      default:
        throw ValidationFailure('OID algoritma hash tidak didukung: $hashAlgoOid');
    }
  }

  static String digestOidToName(String oid) {
    switch (oid) {
      case oidSha1:
        return 'SHA-1';
      case oidSha224:
        return 'SHA-224';
      case oidSha256:
        return 'SHA-256';
      case oidSha384:
        return 'SHA-384';
      case oidSha512:
        return 'SHA-512';
      case oidSha1WithRsa:
        return 'RSA-SHA1';
      case oidSha224WithRsa:
        return 'RSA-SHA224';
      case oidSha256WithRsa:
        return 'RSA-SHA256';
      case oidSha384WithRsa:
        return 'RSA-SHA384';
      case oidSha512WithRsa:
        return 'RSA-SHA512';
      case oidRsassaPss:
        return 'RSA-PSS';
      case oidEcdsaWithSha1:
        return 'ECDSA-SHA1';
      case oidEcdsaWithSha224:
        return 'ECDSA-SHA224';
      case oidEcdsaWithSha256:
        return 'ECDSA-SHA256';
      case oidEcdsaWithSha384:
        return 'ECDSA-SHA384';
      case oidEcdsaWithSha512:
        return 'ECDSA-SHA512';
      default:
        return 'OID-$oid';
    }
  }

  /// Mem-parsing sertifikat X.509 DER (v1 maupun v3 dengan tag `[0] EXPLICIT version`).
  static ParsedX509Certificate parseX509Certificate(Uint8List derBytes) {
    if (derBytes.isEmpty) {
      throw const ValidationFailure('Byte sertifikat X.509 kosong');
    }

    try {
      final parser = ASN1Parser(derBytes);
      final root = parser.nextObject();
      if (root is! ASN1Sequence || root.elements == null || root.elements!.length < 3) {
        throw const ValidationFailure('Struktur X.509 Certificate bukan SEQUENCE 3 elemen');
      }

      return parseX509CertificateSequence(root, fallbackRawBytes: derBytes);
    } on Object catch (e) {
      if (e is AppFailure) rethrow;
      throw ValidationFailure('Gagal mem-parsing sertifikat X.509 DER: $e');
    }
  }

  /// Mem-parsing [ASN1Sequence] sertifikat X.509 sambil mempertahankan byte mentah DER-nya.
  static ParsedX509Certificate parseX509CertificateSequence(
    ASN1Sequence certSeq, {
    Uint8List? fallbackRawBytes,
  }) {
    final elements = certSeq.elements;
    if (elements == null || elements.length < 3) {
      throw const ValidationFailure('Sertifikat X.509 tidak lengkap (< 3 komponen)');
    }

    final tbsObj = elements[0];
    if (tbsObj is! ASN1Sequence || tbsObj.elements == null || tbsObj.elements!.length < 6) {
      throw const ValidationFailure('TBSCertificate tidak valid');
    }

    final rawTbs = exactDerBytes(tbsObj);
    if (rawTbs.isEmpty) {
      throw const ValidationFailure('Byte mentah TBSCertificate tidak tersedia');
    }

    final tbsElems = tbsObj.elements!;
    // X.509 v3 memiliki field [0] EXPLICIT version pada indeks 0 (tag 0xA0)
    final bool hasExplicitVersion = tbsElems[0].tag == 0xA0;
    final int offset = hasExplicitVersion ? 1 : 0;

    if (tbsElems.length < offset + 6) {
      throw const ValidationFailure('Elemen TBSCertificate X.509 terpotong');
    }

    final serialObj = tbsElems[offset] as ASN1Integer;
    final serialHex = (serialObj.integer ?? BigInt.zero).toRadixString(16).toUpperCase();

    final issuerSeq = tbsElems[offset + 2] as ASN1Sequence;
    final issuerParsed = _parseDistinguishedName(issuerSeq);

    final validitySeq = tbsElems[offset + 3] as ASN1Sequence;
    if (validitySeq.elements == null || validitySeq.elements!.length < 2) {
      throw const ValidationFailure('Validity X.509 tidak memiliki notBefore & notAfter');
    }
    final notBefore = _parseAsn1TimeStrict(validitySeq.elements![0]);
    final notAfter = _parseAsn1TimeStrict(validitySeq.elements![1]);

    final subjectSeq = tbsElems[offset + 4] as ASN1Sequence;
    final subjectParsed = _parseDistinguishedName(subjectSeq);

    final spkiObj = tbsElems[offset + 5];
    final spkiBytes = exactDerBytes(spkiObj);
    if (spkiBytes.isEmpty) {
      throw const ValidationFailure('SubjectPublicKeyInfo sertifikat X.509 kosong');
    }

    final sigAlgSeq = elements[1] as ASN1Sequence;
    final sigAlgParsed = parseAlgorithmIdentifier(sigAlgSeq);

    final sigBitString = elements[2];
    if (sigBitString is! ASN1BitString || sigBitString.stringValues == null) {
      throw const ValidationFailure('SignatureValue X.509 bukan BIT STRING valid');
    }
    final certSigBytes = Uint8List.fromList(sigBitString.stringValues!);

    return ParsedX509Certificate(
      subject: subjectParsed.formatted,
      issuer: issuerParsed.formatted,
      subjectCountry: subjectParsed.country,
      subjectOrganization: subjectParsed.organization,
      subjectCommonName: subjectParsed.commonName,
      serialNumberHex: serialHex,
      notBefore: notBefore,
      notAfter: notAfter,
      rawTbsCertificate: rawTbs,
      signatureAlgorithmOid: sigAlgParsed.oid,
      signaturePssParams: sigAlgParsed.pssParams,
      signatureBytes: certSigBytes,
      subjectPublicKeyInfoBytes: spkiBytes,
      rawCertificateBytes: fallbackRawBytes ?? exactDerBytes(certSeq),
    );
  }

  /// Mengekstrak OID algoritma & parameter RSASSA-PSS (jika ada) dari `AlgorithmIdentifier SEQUENCE`.
  static ({String oid, RsaPssParams? pssParams}) parseAlgorithmIdentifier(ASN1Sequence seq) {
    if (seq.elements == null || seq.elements!.isEmpty || seq.elements![0] is! ASN1ObjectIdentifier) {
      throw const ValidationFailure('AlgorithmIdentifier tidak memiliki OID');
    }
    final oid = (seq.elements![0] as ASN1ObjectIdentifier).objectIdentifierAsString ?? '';
    RsaPssParams? pssParams;
    if (oid == oidRsassaPss) {
      final paramsObj = seq.elements!.length > 1 ? seq.elements![1] : null;
      pssParams = _parseRsaPssParams(paramsObj);
    }
    return (oid: oid, pssParams: pssParams);
  }

  static RsaPssParams _parseRsaPssParams(ASN1Object? paramsObj) {
    String hashOid = oidSha1;
    String mgfHashOid = oidSha1;
    int saltLen = 20;

    if (paramsObj is ASN1Sequence && paramsObj.elements != null) {
      for (final elem in paramsObj.elements!) {
        if (elem.tag == 0xA0 && elem.valueBytes != null) {
          final inner = ASN1Parser(elem.valueBytes!).nextObject();
          if (inner is ASN1Sequence && inner.elements != null && inner.elements!.isNotEmpty) {
            final oidObj = inner.elements![0];
            if (oidObj is ASN1ObjectIdentifier && oidObj.objectIdentifierAsString != null) {
              hashOid = oidObj.objectIdentifierAsString!;
              mgfHashOid = hashOid;
            }
          }
        } else if (elem.tag == 0xA1 && elem.valueBytes != null) {
          final mgfSeq = ASN1Parser(elem.valueBytes!).nextObject();
          if (mgfSeq is ASN1Sequence && mgfSeq.elements != null && mgfSeq.elements!.length >= 2) {
            final mgfHashSeq = mgfSeq.elements![1];
            if (mgfHashSeq is ASN1Sequence &&
                mgfHashSeq.elements != null &&
                mgfHashSeq.elements!.isNotEmpty &&
                mgfHashSeq.elements![0] is ASN1ObjectIdentifier) {
              mgfHashOid =
                  (mgfHashSeq.elements![0] as ASN1ObjectIdentifier).objectIdentifierAsString ?? hashOid;
            }
          }
        } else if (elem.tag == 0xA2 && elem.valueBytes != null) {
          final saltInt = ASN1Parser(elem.valueBytes!).nextObject();
          if (saltInt is ASN1Integer && saltInt.integer != null) {
            saltLen = saltInt.integer!.toInt();
          }
        }
      }
    }

    return RsaPssParams(
      hashAlgorithmOid: hashOid,
      mgfHashAlgorithmOid: mgfHashOid,
      saltLength: saltLen,
    );
  }

  /// Mendekode byte DER `SubjectPublicKeyInfo` menjadi `RSAPublicKey` atau `ECPublicKey`.
  static AsymmetricKey decodePublicKeyFromSpki(Uint8List spkiDer) {
    final parser = ASN1Parser(spkiDer);
    final spkiSeq = parser.nextObject();
    if (spkiSeq is! ASN1Sequence || spkiSeq.elements == null || spkiSeq.elements!.length < 2) {
      throw const ValidationFailure('Struktur SubjectPublicKeyInfo tidak valid');
    }

    final algSeq = spkiSeq.elements![0] as ASN1Sequence;
    final algOid = (algSeq.elements![0] as ASN1ObjectIdentifier).objectIdentifierAsString ?? '';
    final bitString = spkiSeq.elements![1];
    if (bitString is! ASN1BitString || bitString.stringValues == null) {
      throw const ValidationFailure('SubjectPublicKey BIT STRING tidak valid');
    }
    final keyBytes = Uint8List.fromList(bitString.stringValues!);

    if (algOid == oidRsaEncryption || algOid == oidRsassaPss) {
      final rsaSeq = ASN1Parser(keyBytes).nextObject();
      if (rsaSeq is! ASN1Sequence || rsaSeq.elements == null || rsaSeq.elements!.length < 2) {
        throw const ValidationFailure('RSAPublicKey ASN.1 dalam SPKI tidak valid');
      }
      final modulus = (rsaSeq.elements![0] as ASN1Integer).integer;
      final exponent = (rsaSeq.elements![1] as ASN1Integer).integer;
      if (modulus == null || exponent == null || modulus <= BigInt.zero) {
        throw const ValidationFailure('Parameter modulus/exponent RSA tidak valid');
      }
      return RSAPublicKey(modulus, exponent);
    }

    if (algOid == oidEcPublicKey) {
      if (algSeq.elements!.length < 2 || algSeq.elements![1] is! ASN1ObjectIdentifier) {
        throw const ValidationFailure('Named curve OID pada EC SubjectPublicKeyInfo tidak ditemukan');
      }
      final curveOid = (algSeq.elements![1] as ASN1ObjectIdentifier).objectIdentifierAsString ?? '';
      final domainParams = ecDomainParametersFromOid(curveOid);
      final point = domainParams.curve.decodePoint(keyBytes);
      if (point == null || point.isInfinity) {
        throw const ValidationFailure('Titik kunci publik EC pada SPKI tidak valid');
      }
      return ECPublicKey(point, domainParams);
    }

    throw ValidationFailure('Algoritma kunci publik SPKI tidak didukung: $algOid');
  }

  /// Mendukung kurva eliptik standar ICAO Doc 9303: NIST P-256/P-384/P-521 dan Brainpool r1.
  static ECDomainParameters ecDomainParametersFromOid(String curveOid) {
    switch (curveOid) {
      case '1.2.840.10045.3.1.7': // secp256r1 / prime256v1 / NIST P-256
        return ECCurve_secp256r1();
      case '1.3.132.0.34': // secp384r1 / NIST P-384
        return ECCurve_secp384r1();
      case '1.3.132.0.35': // secp521r1 / NIST P-521
        return ECCurve_secp521r1();
      case '1.3.36.3.3.2.8.1.1.5': // brainpoolP224r1
        return ECCurve_brainpoolp224r1();
      case '1.3.36.3.3.2.8.1.1.7': // brainpoolP256r1
        return ECCurve_brainpoolp256r1();
      case '1.3.36.3.3.2.8.1.1.9': // brainpoolP320r1
        return ECCurve_brainpoolp320r1();
      case '1.3.36.3.3.2.8.1.1.11': // brainpoolP384r1
        return ECCurve_brainpoolp384r1();
      case '1.3.36.3.3.2.8.1.1.13': // brainpoolP512r1
        return ECCurve_brainpoolp512r1();
      default:
        throw ValidationFailure('Kurva ECDSA dengan OID $curveOid tidak didukung');
    }
  }

  /// Memverifikasi tanda tangan digital [signatureBytes] atas [dataBytes] secara matematis.
  static bool verifySignature({
    required Uint8List dataBytes,
    required Uint8List signatureBytes,
    required String signatureAlgorithmOid,
    required Uint8List subjectPublicKeyInfoBytes,
    RsaPssParams? pssParams,
    String? fallbackDigestAlgorithmOid,
  }) {
    if (dataBytes.isEmpty || signatureBytes.isEmpty || subjectPublicKeyInfoBytes.isEmpty) {
      return false;
    }

    final pubKey = decodePublicKeyFromSpki(subjectPublicKeyInfoBytes);

    if (pubKey is RSAPublicKey) {
      if (signatureAlgorithmOid == oidRsassaPss) {
        final effectivePss = pssParams ??
            const RsaPssParams(
              hashAlgorithmOid: oidSha256,
              mgfHashAlgorithmOid: oidSha256,
              saltLength: 32,
            );
        final contentDigest = _createPointyCastleDigest(effectivePss.hashAlgorithmOid);
        final mgfDigest = _createPointyCastleDigest(effectivePss.mgfHashAlgorithmOid);
        final pssSigner = PSSSigner(RSAEngine(), contentDigest, mgfDigest);
        pssSigner.init(
          false,
          ParametersWithSaltConfiguration(
            PublicKeyParameter<RSAPublicKey>(pubKey),
            _VerificationNoOpRandom(),
            effectivePss.saltLength,
          ),
        );
        return pssSigner.verifySignature(dataBytes, PSSSignature(signatureBytes));
      }

      final digestOid = _resolveRsaDigestOid(
        signatureAlgorithmOid,
        fallbackDigestAlgorithmOid: fallbackDigestAlgorithmOid,
      );
      final prefixHex = _rsaDigestPrefixes[digestOid];
      if (prefixHex == null) {
        throw ValidationFailure('Digest RSA PKCS#1 v1.5 tidak didukung: $digestOid');
      }
      final rsaSigner = RSASigner(_createPointyCastleDigest(digestOid), prefixHex);
      rsaSigner.init(false, PublicKeyParameter<RSAPublicKey>(pubKey));
      return rsaSigner.verifySignature(dataBytes, RSASignature(signatureBytes));
    }

    if (pubKey is ECPublicKey) {
      final digestOid = _resolveEcdsaDigestOid(
        signatureAlgorithmOid,
        fallbackDigestAlgorithmOid: fallbackDigestAlgorithmOid,
      );
      final ecSig = _decodeEcdsaSignature(signatureBytes);
      final ecdsaSigner = ECDSASigner(_createPointyCastleDigest(digestOid));
      ecdsaSigner.init(false, PublicKeyParameter<ECPublicKey>(pubKey));
      return ecdsaSigner.verifySignature(dataBytes, ecSig);
    }

    return false;
  }

  static Digest _createPointyCastleDigest(String digestOid) {
    switch (digestOid) {
      case oidSha1:
        return SHA1Digest();
      case oidSha224:
        return SHA224Digest();
      case oidSha256:
        return SHA256Digest();
      case oidSha384:
        return SHA384Digest();
      case oidSha512:
        return SHA512Digest();
      default:
        throw ValidationFailure('OID digest PointyCastle tidak didukung: $digestOid');
    }
  }

  static String _resolveRsaDigestOid(
    String sigAlgoOid, {
    String? fallbackDigestAlgorithmOid,
  }) {
    switch (sigAlgoOid) {
      case oidSha1WithRsa:
        return oidSha1;
      case oidSha224WithRsa:
        return oidSha224;
      case oidSha256WithRsa:
        return oidSha256;
      case oidSha384WithRsa:
        return oidSha384;
      case oidSha512WithRsa:
        return oidSha512;
      case oidRsaEncryption:
        if (fallbackDigestAlgorithmOid != null && fallbackDigestAlgorithmOid.isNotEmpty) {
          return fallbackDigestAlgorithmOid;
        }
        throw const ValidationFailure('SignerInfo RSA tanpa OID hash digest');
      default:
        throw ValidationFailure('Algoritma tanda tangan RSA tidak didukung: $sigAlgoOid');
    }
  }

  static String _resolveEcdsaDigestOid(
    String sigAlgoOid, {
    String? fallbackDigestAlgorithmOid,
  }) {
    switch (sigAlgoOid) {
      case oidEcdsaWithSha1:
        return oidSha1;
      case oidEcdsaWithSha224:
        return oidSha224;
      case oidEcdsaWithSha256:
        return oidSha256;
      case oidEcdsaWithSha384:
        return oidSha384;
      case oidEcdsaWithSha512:
        return oidSha512;
      case oidEcPublicKey:
        if (fallbackDigestAlgorithmOid != null && fallbackDigestAlgorithmOid.isNotEmpty) {
          return fallbackDigestAlgorithmOid;
        }
        throw const ValidationFailure('SignerInfo ECDSA tanpa OID hash digest');
      default:
        throw ValidationFailure('Algoritma tanda tangan ECDSA tidak didukung: $sigAlgoOid');
    }
  }

  static ECSignature _decodeEcdsaSignature(Uint8List signatureBytes) {
    // Format X.509 / CMS standar: DER SEQUENCE { r INTEGER, s INTEGER }
    if (signatureBytes.isNotEmpty && signatureBytes[0] == 0x30) {
      final seq = ASN1Parser(signatureBytes).nextObject();
      if (seq is ASN1Sequence && seq.elements != null && seq.elements!.length >= 2) {
        final r = (seq.elements![0] as ASN1Integer).integer;
        final s = (seq.elements![1] as ASN1Integer).integer;
        if (r != null && s != null && r > BigInt.zero && s > BigInt.zero) {
          return ECSignature(r, s);
        }
      }
      throw const ValidationFailure('Tanda tangan ECDSA ASN.1 DER tidak valid');
    }

    // Format IEEE P1363 raw (r || s), kadang dipakai kartu e-Paspor tertentu
    if (signatureBytes.length >= 32 && signatureBytes.length.isEven) {
      final half = signatureBytes.length ~/ 2;
      final r = _bytesToPositiveBigInt(signatureBytes.sublist(0, half));
      final s = _bytesToPositiveBigInt(signatureBytes.sublist(half));
      if (r > BigInt.zero && s > BigInt.zero) {
        return ECSignature(r, s);
      }
    }

    throw const ValidationFailure('Format byte tanda tangan ECDSA tidak dikenali');
  }

  static BigInt _bytesToPositiveBigInt(Uint8List bytes) {
    BigInt result = BigInt.zero;
    for (final b in bytes) {
      result = (result << 8) | BigInt.from(b);
    }
    return result;
  }

  static ({
    String formatted,
    String? country,
    String? organization,
    String? commonName,
  }) _parseDistinguishedName(ASN1Sequence nameSeq) {
    final buffer = StringBuffer();
    String? country;
    String? organization;
    String? commonName;

    for (final rdnElem in nameSeq.elements ?? const <ASN1Object>[]) {
      if (rdnElem is ASN1Set && rdnElem.elements != null) {
        for (final attrObj in rdnElem.elements!) {
          if (attrObj is! ASN1Sequence ||
              attrObj.elements == null ||
              attrObj.elements!.length < 2 ||
              attrObj.elements![0] is! ASN1ObjectIdentifier) {
            continue;
          }
          final oid = (attrObj.elements![0] as ASN1ObjectIdentifier).objectIdentifierAsString;
          final valObj = attrObj.elements![1];
          final valStr = _decodeAsn1String(valObj);

          String label = 'OID.$oid';
          if (oid == '2.5.4.3') {
            label = 'CN';
            commonName ??= valStr;
          } else if (oid == '2.5.4.6') {
            label = 'C';
            country ??= valStr;
          } else if (oid == '2.5.4.10') {
            label = 'O';
            organization ??= valStr;
          } else if (oid == '2.5.4.11') {
            label = 'OU';
          }

          if (buffer.isNotEmpty) buffer.write(', ');
          buffer.write('$label=$valStr');
        }
      }
    }

    return (
      formatted: buffer.isEmpty ? 'Unknown DN' : buffer.toString(),
      country: country,
      organization: organization,
      commonName: commonName,
    );
  }

  static String _decodeAsn1String(ASN1Object valObj) {
    if (valObj is ASN1PrintableString) return valObj.stringValue ?? '';
    if (valObj is ASN1UTF8String) return valObj.utf8StringValue ?? '';
    if (valObj is ASN1IA5String) return valObj.stringValue ?? '';
    if (valObj is ASN1TeletextString) return valObj.stringValue ?? '';
    final bytes = valObj.valueBytes;
    if (bytes == null) return '';
    return utf8.decode(bytes, allowMalformed: true);
  }

  static DateTime _parseAsn1TimeStrict(ASN1Object timeObj) {
    if (timeObj is ASN1UtcTime && timeObj.time != null) {
      return timeObj.time!.toUtc();
    }
    if (timeObj is ASN1GeneralizedTime && timeObj.dateTimeValue != null) {
      return timeObj.dateTimeValue!.toUtc();
    }
    throw ValidationFailure(
      'Waktu validitas sertifikat X.509 tidak sah (tag=0x${timeObj.tag?.toRadixString(16) ?? "unknown"})',
    );
  }
}

/// SecureRandom no-op khusus inisialisasi PSSSigner mode verifikasi (tidak pernah dipakai untuk RNG).
class _VerificationNoOpRandom implements SecureRandom {
  @override
  String get algorithmName => 'VerificationNoOpRandom';

  @override
  int nextUint8() => throw UnsupportedError('RNG tidak dibutuhkan saat verifikasi PSS');

  @override
  int nextUint16() => throw UnsupportedError('RNG tidak dibutuhkan saat verifikasi PSS');

  @override
  int nextUint32() => throw UnsupportedError('RNG tidak dibutuhkan saat verifikasi PSS');

  @override
  BigInt nextBigInteger(int bitLength) =>
      throw UnsupportedError('RNG tidak dibutuhkan saat verifikasi PSS');

  @override
  Uint8List nextBytes(int count) =>
      throw UnsupportedError('RNG tidak dibutuhkan saat verifikasi PSS');

  @override
  void seed(CipherParameters params) {}
}
