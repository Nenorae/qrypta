// lib/src/features/authentication/data/nfc/sod_parser.dart

import 'dart:typed_data';
import 'package:pointycastle/asn1.dart';
import 'package:qrypta/src/core/error/app_failure.dart';
import 'package:qrypta/src/features/authentication/data/nfc/x509_crypto_helper.dart';

/// Struktur data Security Object (EF.SOD) yang telah di-decode dari ASN.1 CMS SignedData (Phase 8.2 & Fase 3).
class ParsedSod {
  final String ldsHashAlgorithmOid;
  final String ldsHashAlgorithmName;
  final Map<int, Uint8List> dataGroupHashes;
  final Uint8List rawEContent;
  final Uint8List expectedEContentDigest;
  final Uint8List rawSignedAttrs;
  final String signerDigestAlgorithmOid;
  final String signatureAlgorithmOid;
  final RsaPssParams? signaturePssParams;
  final Uint8List signatureBytes;
  final DscCertificate dscCertificate;

  const ParsedSod({
    required this.ldsHashAlgorithmOid,
    required this.ldsHashAlgorithmName,
    required this.dataGroupHashes,
    required this.rawEContent,
    required this.expectedEContentDigest,
    required this.rawSignedAttrs,
    required this.signerDigestAlgorithmOid,
    required this.signatureAlgorithmOid,
    this.signaturePssParams,
    required this.signatureBytes,
    required this.dscCertificate,
  });
}

/// Metadata sertifikat Document Signer Certificate (DSC) yang diekstrak dari EF.SOD (Phase 8.2 & Fase 3).
class DscCertificate {
  final String subject;
  final String issuer;
  final String serialNumber;
  final DateTime notBefore;
  final DateTime notAfter;
  final String signatureAlgorithmOid;
  final RsaPssParams? signaturePssParams;
  final Uint8List rawCertificateBytes;
  final Uint8List rawTbsCertificate;
  final Uint8List certSignatureBytes;
  final Uint8List? subjectPublicKey;

  const DscCertificate({
    required this.subject,
    required this.issuer,
    required this.serialNumber,
    required this.notBefore,
    required this.notAfter,
    required this.signatureAlgorithmOid,
    this.signaturePssParams,
    required this.rawCertificateBytes,
    required this.rawTbsCertificate,
    required this.certSignatureBytes,
    this.subjectPublicKey,
  });

  bool isExpired([DateTime? now]) {
    final current = (now ?? DateTime.now()).toUtc();
    return current.isBefore(notBefore.toUtc()) || current.isAfter(notAfter.toUtc());
  }
}

/// Parser ASN.1 DER untuk EF.SOD (Tag 77 / CMS SignedData OID 1.2.840.113549.1.7.2).
class SodParser {
  static const String oidSignedData = '1.2.840.113549.1.7.2';
  static const String oidLdsSecurityObject = '2.23.136.1.1.1';
  static const String oidMessageDigest = '1.2.840.113549.1.9.4';
  static const String oidContentType = '1.2.840.113549.1.9.3';

  static const String oidSha1 = X509CryptoHelper.oidSha1;
  static const String oidSha224 = X509CryptoHelper.oidSha224;
  static const String oidSha256 = X509CryptoHelper.oidSha256;
  static const String oidSha384 = X509CryptoHelper.oidSha384;
  static const String oidSha512 = X509CryptoHelper.oidSha512;
  static const String oidRsaEncryption = X509CryptoHelper.oidRsaEncryption;
  static const String oidSha1WithRsa = X509CryptoHelper.oidSha1WithRsa;
  static const String oidSha224WithRsa = X509CryptoHelper.oidSha224WithRsa;
  static const String oidSha256WithRsa = X509CryptoHelper.oidSha256WithRsa;
  static const String oidSha384WithRsa = X509CryptoHelper.oidSha384WithRsa;
  static const String oidSha512WithRsa = X509CryptoHelper.oidSha512WithRsa;
  static const String oidRsassaPss = X509CryptoHelper.oidRsassaPss;
  static const String oidEcPublicKey = X509CryptoHelper.oidEcPublicKey;
  static const String oidEcdsaWithSha256 = X509CryptoHelper.oidEcdsaWithSha256;
  static const String oidEcdsaWithSha384 = X509CryptoHelper.oidEcdsaWithSha384;
  static const String oidEcdsaWithSha512 = X509CryptoHelper.oidEcdsaWithSha512;

  /// Mem-parsing raw bytes EF.SOD menjadi objek terstruktur [ParsedSod].
  static ParsedSod parse(Uint8List rawBytes) {
    if (rawBytes.isEmpty) {
      throw const ValidationFailure('Byte data EF.SOD kosong');
    }

    try {
      final Uint8List derBytes = _unwrapTag77IfPresent(rawBytes);
      final topObject = ASN1Parser(derBytes).nextObject();
      if (topObject is! ASN1Sequence || topObject.elements == null || topObject.elements!.length < 2) {
        throw const ValidationFailure('ContentInfo EF.SOD bukan SEQUENCE ASN.1 yang valid');
      }

      final contentTypeOid =
          (topObject.elements![0] as ASN1ObjectIdentifier).objectIdentifierAsString;
      if (contentTypeOid != oidSignedData) {
        throw ValidationFailure('ContentType EF.SOD bukan SignedData: $contentTypeOid');
      }

      final contentWrapper = topObject.elements![1];
      final ASN1Sequence signedDataSeq;
      if (contentWrapper is ASN1Sequence) {
        signedDataSeq = contentWrapper;
      } else {
        signedDataSeq = ASN1Parser(contentWrapper.valueBytes).nextObject() as ASN1Sequence;
      }

      final sdElems = signedDataSeq.elements;
      if (sdElems == null || sdElems.length < 4) {
        throw const ValidationFailure('SignedData EF.SOD tidak lengkap');
      }

      // Parse encapContentInfo (index 2)
      final encapContentInfo = sdElems[2] as ASN1Sequence;
      final encapTypeOid =
          (encapContentInfo.elements![0] as ASN1ObjectIdentifier).objectIdentifierAsString;
      if (encapTypeOid != oidLdsSecurityObject) {
        throw ValidationFailure('EncapContentInfo bukan LDSSecurityObject: $encapTypeOid');
      }

      final eContentOctets = encapContentInfo.elements![1];
      final Uint8List rawEContent;
      if (eContentOctets is ASN1OctetString) {
        rawEContent = eContentOctets.valueBytes!;
      } else {
        final inner = ASN1Parser(eContentOctets.valueBytes).nextObject();
        rawEContent = inner is ASN1OctetString ? inner.valueBytes! : eContentOctets.valueBytes!;
      }

      // Parse LDSSecurityObject
      final ldsSeq = ASN1Parser(rawEContent).nextObject() as ASN1Sequence;
      final hashAlgoSeq = ldsSeq.elements![1] as ASN1Sequence;
      final ldsHashAlgoOid =
          (hashAlgoSeq.elements![0] as ASN1ObjectIdentifier).objectIdentifierAsString ?? oidSha256;
      final dgHashSeq = ldsSeq.elements![2] as ASN1Sequence;

      final Map<int, Uint8List> dgHashes = {};
      for (final elem in dgHashSeq.elements!) {
        final dgHashItem = elem as ASN1Sequence;
        final dgNum = (dgHashItem.elements![0] as ASN1Integer).integer!.toInt();
        final dgVal = (dgHashItem.elements![1] as ASN1OctetString).valueBytes!;
        dgHashes[dgNum] = dgVal;
      }

      // Cari [0] certificates dan SignerInfos SET di SignedData (index >= 3)
      ASN1Object? certsObj;
      ASN1Set? signerInfosSet;
      for (int i = 3; i < sdElems.length; i++) {
        final elem = sdElems[i];
        if (elem.tag == 0xA0) {
          certsObj = elem;
        } else if (elem is ASN1Set && i == sdElems.length - 1) {
          signerInfosSet = elem;
        } else if (elem is ASN1Set && certsObj == null) {
          certsObj = elem;
        }
      }

      if (signerInfosSet == null ||
          signerInfosSet.elements == null ||
          signerInfosSet.elements!.isEmpty) {
        throw const ValidationFailure('SignerInfos EF.SOD kosong atau tidak ditemukan');
      }

      // Parse SignerInfo[0] sesuai RFC 5652:
      // version(0), sid(1), digestAlgorithm(2), [0] signedAttrs (opsional), signatureAlgorithm, signature
      final signerInfo = signerInfosSet.elements![0] as ASN1Sequence;
      final siElems = signerInfo.elements!;
      if (siElems.length < 5) {
        throw const ValidationFailure('Elemen SignerInfo EF.SOD tidak lengkap');
      }

      final signerDigestSeq = siElems[2] as ASN1Sequence;
      final signerDigestAlgoOid =
          (signerDigestSeq.elements![0] as ASN1ObjectIdentifier).objectIdentifierAsString ??
              ldsHashAlgoOid;

      ASN1Object? signedAttrsObj;
      String sigAlgoOid = '';
      RsaPssParams? sigPssParams;
      Uint8List sigBytes = Uint8List(0);

      for (int i = 3; i < siElems.length; i++) {
        final elem = siElems[i];
        if (elem.tag == 0xA0) {
          signedAttrsObj = elem;
        } else if (elem is ASN1Sequence && sigAlgoOid.isEmpty) {
          final parsedAlg = X509CryptoHelper.parseAlgorithmIdentifier(elem);
          sigAlgoOid = parsedAlg.oid;
          sigPssParams = parsedAlg.pssParams;
        } else if (elem is ASN1OctetString) {
          sigBytes = elem.valueBytes ?? Uint8List(0);
        }
      }

      // RFC 5652 §5.4: untuk verifikasi tanda tangan, outer tag [0] (0xA0) diganti SET (0x31)
      Uint8List expectedDigest = Uint8List(0);
      Uint8List rawSignedAttrs = Uint8List(0);

      if (signedAttrsObj != null) {
        final encodedAttrs = X509CryptoHelper.exactDerBytes(signedAttrsObj);
        if (encodedAttrs.isNotEmpty) {
          rawSignedAttrs = encodedAttrs;
          rawSignedAttrs[0] = 0x31; // EXPLICIT SET OF tag per RFC 5652
        }

        final attrsParser = ASN1Parser(signedAttrsObj.valueBytes);
        while (attrsParser.hasNext()) {
          final attrObj = attrsParser.nextObject();
          if (attrObj is ASN1Sequence && attrObj.elements != null && attrObj.elements!.length >= 2) {
            final attrOid =
                (attrObj.elements![0] as ASN1ObjectIdentifier).objectIdentifierAsString;
            if (attrOid == oidMessageDigest) {
              final attrSet = attrObj.elements![1] as ASN1Set;
              expectedDigest = (attrSet.elements![0] as ASN1OctetString).valueBytes!;
            }
          }
        }
      }

      final dsc = _extractDscCertificate(certsObj);

      return ParsedSod(
        ldsHashAlgorithmOid: ldsHashAlgoOid,
        ldsHashAlgorithmName: X509CryptoHelper.digestOidToName(ldsHashAlgoOid),
        dataGroupHashes: dgHashes,
        rawEContent: rawEContent,
        expectedEContentDigest: expectedDigest,
        rawSignedAttrs: rawSignedAttrs,
        signerDigestAlgorithmOid: signerDigestAlgoOid,
        signatureAlgorithmOid: sigAlgoOid,
        signaturePssParams: sigPssParams,
        signatureBytes: sigBytes,
        dscCertificate: dsc,
      );
    } on Object catch (e) {
      if (e is AppFailure) rethrow;
      throw ValidationFailure('Gagal mengurai struktur ASN.1 EF.SOD: $e');
    }
  }

  static Uint8List _unwrapTag77IfPresent(Uint8List rawBytes) {
    if (rawBytes[0] != 0x77) return rawBytes;
    if (rawBytes.length < 2) {
      throw const ValidationFailure('Header Tag 0x77 EF.SOD terpotong');
    }
    final lenByte = rawBytes[1];
    int offset = 2;
    if ((lenByte & 0x80) != 0) {
      final numLenBytes = lenByte & 0x7F;
      if (numLenBytes == 0 || rawBytes.length < 2 + numLenBytes) {
        throw const ValidationFailure('Panjang ASN.1 Tag 0x77 EF.SOD tidak valid');
      }
      offset = 2 + numLenBytes;
    }
    return rawBytes.sublist(offset);
  }

  static DscCertificate _extractDscCertificate(ASN1Object? certsObj) {
    if (certsObj == null) {
      throw const ValidationFailure('Sertifikat Document Signer (DSC) tidak ditemukan dalam EF.SOD');
    }

    final ASN1Sequence certSeq;
    if (certsObj is ASN1Set && certsObj.elements != null && certsObj.elements!.isNotEmpty) {
      final first = certsObj.elements![0];
      certSeq = first is ASN1Sequence
          ? first
          : (ASN1Parser(X509CryptoHelper.exactDerBytes(first)).nextObject() as ASN1Sequence);
    } else if (certsObj is ASN1Sequence) {
      certSeq = certsObj;
    } else {
      final certParser = ASN1Parser(certsObj.valueBytes);
      final parsedObj = certParser.nextObject();
      if (parsedObj is! ASN1Sequence) {
        throw const ValidationFailure('Elemen sertifikat DSC bukan SEQUENCE X.509');
      }
      certSeq = parsedObj;
    }

    final parsedX509 = X509CryptoHelper.parseX509CertificateSequence(certSeq);

    return DscCertificate(
      subject: parsedX509.subject,
      issuer: parsedX509.issuer,
      serialNumber: parsedX509.serialNumberHex,
      notBefore: parsedX509.notBefore,
      notAfter: parsedX509.notAfter,
      signatureAlgorithmOid: parsedX509.signatureAlgorithmOid,
      signaturePssParams: parsedX509.signaturePssParams,
      rawCertificateBytes: parsedX509.rawCertificateBytes,
      rawTbsCertificate: parsedX509.rawTbsCertificate,
      certSignatureBytes: parsedX509.signatureBytes,
      subjectPublicKey: parsedX509.subjectPublicKeyInfoBytes,
    );
  }
}
