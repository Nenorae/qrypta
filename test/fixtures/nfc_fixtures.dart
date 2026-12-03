// test/fixtures/nfc_fixtures.dart

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:pointycastle/asn1.dart';
import 'package:pointycastle/export.dart';
import 'package:qrypta/src/features/authentication/data/nfc/dg2_parser.dart';
import 'package:qrypta/src/features/authentication/data/nfc/sod_parser.dart';
import 'package:qrypta/src/features/authentication/data/nfc/x509_crypto_helper.dart';

/// Algoritma tanda tangan yang didukung oleh generator spesimen X.509/EF.SOD test L1.
enum SodSignatureSpec {
  ecdsaP256Sha256,
  ecdsaBrainpoolP256Sha256,
  rsa2048Pkcs1Sha256,
  rsa2048PssSha256,
}

/// Bundel spesimen kriptografis e-Passport (EF.SOD, Root CSCA DER, & DSC DER).
class SodTestSpecimen {
  final Uint8List sodBytes;
  final Uint8List cscaDerBytes;
  final Uint8List dscDerBytes;

  const SodTestSpecimen({
    required this.sodBytes,
    required this.cscaDerBytes,
    required this.dscDerBytes,
  });
}

/// Fixture data pembacaan chip NFC e-Passport ICAO Doc 9303 (Level L1).
class NfcTestFixtures {
  /// Spesimen ICAO Utopia TD3 MRZ (Doc 9303 Part 11 Appendix D)
  static const String utopiaMrzLine1 = 'P<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<';
  static const String utopiaMrzLine2 = 'L898902C36UTO7408122F1204159ZE184226B<<<<<10';

  /// Membuat binary DG1 lengkap (Tag 61 -> Tag 5F1F -> 88 byte TD3 MRZ)
  static Uint8List createDg1Binary({String? line1, String? line2}) {
    final l1 = (line1 ?? utopiaMrzLine1).padRight(44, '<').substring(0, 44);
    final l2 = (line2 ?? utopiaMrzLine2).padRight(44, '<').substring(0, 44);
    final mrz88 = utf8.encode('$l1$l2');

    // TLV Tag 5F1F
    final tag5f1f = Uint8List.fromList([0x5F, 0x1F, mrz88.length, ...mrz88]);
    // Outer Tag 61
    final tag61 = Uint8List.fromList([0x61, tag5f1f.length, ...tag5f1f]);
    return tag61;
  }

  /// Membuat binary EF.COM standar ICAO Doc 9303 Part 10
  /// (Tag 60 -> LDS Version 5F01, Unicode Version 5F36, & Tag List 5C)
  static Uint8List createEfComBinary({
    String version = '0107',
    String? unicodeVersion = '040000',
    List<int>? dataGroups,
  }) {
    final vBytes = utf8.encode(version);
    final dgList = dataGroups ?? [0x61, 0x75, 0x6E];

    final doLds = Uint8List.fromList([0x5F, 0x01, vBytes.length, ...vBytes]);
    final doUnicode = unicodeVersion != null
        ? () {
            final uBytes = utf8.encode(unicodeVersion);
            return Uint8List.fromList([0x5F, 0x36, uBytes.length, ...uBytes]);
          }()
        : Uint8List(0);
    final doTags = Uint8List.fromList([0x5C, dgList.length, ...dgList]);
    final content = Uint8List.fromList([...doLds, ...doUnicode, ...doTags]);

    return Uint8List.fromList([0x60, content.length, ...content]);
  }

  static const String _validJpeg16x16Hex =
      'ffd8ffe000104a46494600010100000100010000ffdb004300080606070605080707070909'
      '080a0c140d0c0b0b0c1912130f141d1a1f1e1d1a1c1c20242e2720222c231c1c2837292c30'
      '313434341f27393d38323c2e333432ffdb0043010909090c0b0c180d0d1832211c21323232'
      '32323232323232323232323232323232323232323232323232323232323232323232323232'
      '3232323232323232323232323232ffc00011080010001003012200021101031101ffc4001f'
      '0000010501010101010100000000000000000102030405060708090a0bffc400b510000201'
      '0303020403050504040000017d01020300041105122131410613516107227114328191a108'
      '2342b1c11552d1f02433627282090a161718191a25262728292a3435363738393a43444546'
      '4748494a535455565758595a636465666768696a737475767778797a838485868788898a92'
      '939495969798999aa2a3a4a5a6a7a8a9aab2b3b4b5b6b7b8b9bac2c3c4c5c6c7c8c9cad2d3'
      'd4d5d6d7d8d9dae1e2e3e4e5e6e7e8e9eaf1f2f3f4f5f6f7f8f9faffc4001f010003010101'
      '0101010101010000000000000102030405060708090a0bffc400b511000201020404030407'
      '05040400010277000102031104052131061241510761711322328108144291a1b1c1092333'
      '52f0156272d10a162434e125f11718191a262728292a35363738393a434445464748494a53'
      '5455565758595a636465666768696a737475767778797a82838485868788898a9293949596'
      '9798999aa2a3a4a5a6a7a8a9aab2b3b4b5b6b7b8b9bac2c3c4c5c6c7c8c9cad2d3d4d5d6d7'
      'd8d9dae2e3e4e5e6e7e8e9eaf2f3f4f5f6f7f8f9faffda000c03010002110311003f00e828'
      'a28af40fcd8fffd9';

  static const String _validPng16x16Hex =
      '89504e470d0a1a0a0000000d49484452000000100000001008020000009091683600000019'
      '49444154789c63d4bdb29f8114c04492ea510da31a869406008c4901e0da421a9700000000'
      '49454e44ae426082';

  static Uint8List _hexToBytes(String hex) {
    final clean = hex.replaceAll(RegExp(r'\s+'), '');
    final out = Uint8List(clean.length ~/ 2);
    for (int i = 0; i < out.length; i++) {
      out[i] = int.parse(clean.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }

  /// Byte JPEG 16x16 sintetis yang valid dan dapat didekode penuh oleh dart:ui (non-PII, R9).
  static Uint8List get validSyntheticJpegBytes => _hexToBytes(_validJpeg16x16Hex);

  /// Byte PNG 16x16 sintetis yang valid untuk hasil konversi JP2 native -> PNG (non-PII, R9).
  static Uint8List get validSyntheticPngBytes => _hexToBytes(_validPng16x16Hex);

  /// Membuat payload JPEG valid dengan ukuran minimal [targetSize] byte via segmen COM (FF FE).
  static Uint8List createSyntheticPaddedJpeg({int targetSize = 1024}) {
    final base = validSyntheticJpegBytes;
    if (targetSize <= base.length) return base;

    final int extraNeeded = targetSize - base.length;
    if (extraNeeded < 4) {
      return base;
    }

    // Sisipkan satu segmen COM (FF FE + length_be16 + zero padding) tepat setelah SOI (FF D8)
    final int comPayloadLen = extraNeeded - 4;
    final int comSegmentLen = comPayloadLen + 2; // length field includes its own 2 bytes
    final builder = BytesBuilder();
    builder.add(base.sublist(0, 2)); // FF D8
    builder.addByte(0xFF);
    builder.addByte(0xFE);
    builder.addByte((comSegmentLen >> 8) & 0xFF);
    builder.addByte(comSegmentLen & 0xFF);
    builder.add(Uint8List(comPayloadLen));
    builder.add(base.sublist(2));
    return builder.toBytes();
  }

  /// Membuat payload container JPEG 2000 (.jp2) sintetis diawali Signature Box 00 00 00 0C 6A 50 20 20.
  static Uint8List createSyntheticJp2Payload({int payloadSize = 128}) {
    final size = payloadSize < 24 ? 24 : payloadSize;
    final out = Uint8List(size);
    // Signature Box (12 bytes): 00 00 00 0C 'jP  ' 0D 0A 87 0A
    out.setRange(0, 12, [0x00, 0x00, 0x00, 0x0C, 0x6A, 0x50, 0x20, 0x20, 0x0D, 0x0A, 0x87, 0x0A]);
    // ftyp box ('ftypjp2 ')
    out.setRange(12, 24, [0x00, 0x00, 0x00, 0x0C, 0x66, 0x74, 0x79, 0x70, 0x6A, 0x70, 0x32, 0x20]);
    return out;
  }

  /// Membuat payload JPEG 2000 codestream (.j2k) sintetis diawali SOC+SIZ (FF 4F FF 51).
  static Uint8List createSyntheticJ2kPayload({int payloadSize = 128}) {
    final size = payloadSize < 16 ? 16 : payloadSize;
    final out = Uint8List(size);
    out[0] = 0xFF;
    out[1] = 0x4F; // SOC
    out[2] = 0xFF;
    out[3] = 0x51; // SIZ
    return out;
  }

  /// Membuat binary EF.DG2 sintetis (Tag 75 -> 7F61 -> 7F60 -> 5F2E/7F2E) berisi foto sintetis valid (non-PII, R9).
  static Uint8List createSyntheticDg2Binary({
    int imagePayloadSize = 1024,
    PassportFaceImageFormat format = PassportFaceImageFormat.jpeg,
    bool useTag7f2e = false,
    int numFeaturePoints = 0,
    Uint8List? customImageBytes,
    int width = 16,
    int height = 16,
  }) {
    final Uint8List imageBytes;
    if (customImageBytes != null) {
      imageBytes = customImageBytes;
    } else if (format == PassportFaceImageFormat.jpeg2000Jp2) {
      imageBytes = createSyntheticJp2Payload(payloadSize: imagePayloadSize);
    } else if (format == PassportFaceImageFormat.jpeg2000Codestream) {
      imageBytes = createSyntheticJ2kPayload(payloadSize: imagePayloadSize);
    } else {
      imageBytes = createSyntheticPaddedJpeg(targetSize: imagePayloadSize);
    }

    final int headerLen = 46 + (numFeaturePoints * 8);
    final bdbHeader = Uint8List(headerLen);
    // Magic "FAC\0"
    bdbHeader[0] = 0x46;
    bdbHeader[1] = 0x41;
    bdbHeader[2] = 0x43;
    bdbHeader[3] = 0x00;
    // Version "010\0"
    bdbHeader[4] = 0x30;
    bdbHeader[5] = 0x31;
    bdbHeader[6] = 0x30;
    bdbHeader[7] = 0x00;
    // Total record length (big-endian uint32)
    final totalRecLen = headerLen + imageBytes.length;
    bdbHeader[8] = (totalRecLen >> 24) & 0xFF;
    bdbHeader[9] = (totalRecLen >> 16) & 0xFF;
    bdbHeader[10] = (totalRecLen >> 8) & 0xFF;
    bdbHeader[11] = totalRecLen & 0xFF;
    // Number of facial images = 1
    bdbHeader[12] = 0x00;
    bdbHeader[13] = 0x01;
    // Facial Information Block (offset 14..33): bytes 18..19 = Number of Feature Points
    bdbHeader[18] = (numFeaturePoints >> 8) & 0xFF;
    bdbHeader[19] = numFeaturePoints & 0xFF;

    // Image Info Block mulai 34 + (numFeaturePoints * 8)
    final int imageInfoOffset = 34 + (numFeaturePoints * 8);
    bdbHeader[imageInfoOffset + 1] = format.isJpeg2000 ? 0x01 : 0x00;
    bdbHeader[imageInfoOffset + 2] = (width >> 8) & 0xFF;
    bdbHeader[imageInfoOffset + 3] = width & 0xFF;
    bdbHeader[imageInfoOffset + 4] = (height >> 8) & 0xFF;
    bdbHeader[imageInfoOffset + 5] = height & 0xFF;

    final bdb = Uint8List.fromList([...bdbHeader, ...imageBytes]);
    final bdbTag = useTag7f2e ? [0x7F, 0x2E] : [0x5F, 0x2E];
    final tlvBdb = _encodeBerTlv(bdbTag, bdb);
    final tlvA1 = _encodeBerTlv([0xA1], Uint8List.fromList([0x81, 0x01, 0x02]));
    final tlv7f60 = _encodeBerTlv([0x7F, 0x60], Uint8List.fromList([...tlvA1, ...tlvBdb]));
    final tlv02 = _encodeBerTlv([0x02], Uint8List.fromList([0x01]));
    final tlv7f61 = _encodeBerTlv([0x7F, 0x61], Uint8List.fromList([...tlv02, ...tlv7f60]));
    return _encodeBerTlv([0x75], tlv7f61);
  }

  static Uint8List _encodeBerTlv(List<int> tagBytes, Uint8List value) {
    final builder = BytesBuilder();
    builder.add(tagBytes);
    if (value.length < 0x80) {
      builder.addByte(value.length);
    } else if (value.length <= 0xFF) {
      builder.addByte(0x81);
      builder.addByte(value.length);
    } else if (value.length <= 0xFFFF) {
      builder.addByte(0x82);
      builder.addByte((value.length >> 8) & 0xFF);
      builder.addByte(value.length & 0xFF);
    } else {
      builder.addByte(0x83);
      builder.addByte((value.length >> 16) & 0xFF);
      builder.addByte((value.length >> 8) & 0xFF);
      builder.addByte(value.length & 0xFF);
    }
    builder.add(value);
    return builder.toBytes();
  }

  /// Membangun binary EF.SOD + CSCA X.509 + DSC X.509 dengan tanda tangan kriptografis nyata.
  static SodTestSpecimen createSodSpecimen({
    required Uint8List dg1Bytes,
    Uint8List? dg2Bytes,
    String countryCode = 'UTO',
    SodSignatureSpec signatureSpec = SodSignatureSpec.ecdsaP256Sha256,
    String ldsHashOid = SodParser.oidSha256,
    bool corruptDgHash = false,
    bool corruptSignature = false,
    bool corruptDscCertSignature = false,
    bool emptySignature = false,
    bool expiredDsc = false,
    bool expiredCsca = false,
    bool useX509V1Dsc = false,
    DateTime? cscaNotBefore,
    DateTime? cscaNotAfter,
    DateTime? dscNotBefore,
    DateTime? dscNotAfter,
    BigInt? cscaSerial,
    String? cscaCommonName,
  }) {
    // 1. Hash DG1 (dan DG2 jika disediakan)
    final dg1Hash = X509CryptoHelper.computeDigest(dg1Bytes, ldsHashOid);
    final effectiveDg1Hash = corruptDgHash
        ? Uint8List.fromList(dg1Hash.map((b) => b ^ 0xFF).toList())
        : dg1Hash;

    final dgHashElements = <ASN1Sequence>[
      ASN1Sequence(elements: [
        ASN1Integer(BigInt.one), // DG1
        ASN1OctetString(octets: effectiveDg1Hash),
      ]),
    ];

    if (dg2Bytes != null) {
      final dg2Hash = X509CryptoHelper.computeDigest(dg2Bytes, ldsHashOid);
      dgHashElements.add(
        ASN1Sequence(elements: [
          ASN1Integer(BigInt.from(2)), // DG2
          ASN1OctetString(octets: dg2Hash),
        ]),
      );
    }

    // 2. LDSSecurityObject
    final ldsSeq = ASN1Sequence(elements: [
      ASN1Integer(BigInt.zero),
      ASN1Sequence(elements: [
        ASN1ObjectIdentifier.fromIdentifierString(ldsHashOid),
        ASN1Null(),
      ]),
      ASN1Sequence(elements: dgHashElements),
    ]);
    final ldsBytes = ldsSeq.encode();

    // 3. messageDigest = Hash(ldsBytes)
    final eContentDigest = X509CryptoHelper.computeDigest(ldsBytes, SodParser.oidSha256);

    // 4. signedAttrs DER SET (lalu di-tag [0] IMPLICIT 0xA0 dalam SignerInfo per RFC 5652 §5.4)
    final signedAttrsSet = ASN1Set(elements: [
      ASN1Sequence(elements: [
        ASN1ObjectIdentifier.fromIdentifierString(SodParser.oidContentType),
        ASN1Set(elements: [
          ASN1ObjectIdentifier.fromIdentifierString(SodParser.oidLdsSecurityObject),
        ]),
      ]),
      ASN1Sequence(elements: [
        ASN1ObjectIdentifier.fromIdentifierString(SodParser.oidMessageDigest),
        ASN1Set(elements: [
          ASN1OctetString(octets: eContentDigest),
        ]),
      ]),
    ]);
    final signedAttrsDerForSigning = signedAttrsSet.encode();
    final signedAttrsImplicit = ASN1Object.fromBytes(
      Uint8List.fromList([0xA0, ...signedAttrsDerForSigning.sublist(1)]),
    );

    // 5. Keypairs & identitas X.509 CSCA + DSC
    final keys = _FixtureKeyCache.getPair(signatureSpec);
    final cscaDn = _buildDn(
      countryCode: countryCode,
      commonName: cscaCommonName ?? '$countryCode CSCA Root',
      organization: '$countryCode Passport Authority',
    );
    final dscDn = _buildDn(
      countryCode: countryCode,
      commonName: '$countryCode Document Signer DS-2024',
      organization: '$countryCode Passport Authority',
    );

    final effCscaNotBefore =
        cscaNotBefore ?? (expiredCsca ? DateTime.utc(2010, 1, 1) : DateTime.utc(2020, 1, 1));
    final effCscaNotAfter =
        cscaNotAfter ?? (expiredCsca ? DateTime.utc(2015, 1, 1) : DateTime.utc(2035, 12, 31));
    final effDscNotBefore =
        dscNotBefore ?? (expiredDsc ? DateTime.utc(2010, 1, 1) : DateTime.utc(2022, 1, 1));
    final effDscNotAfter =
        dscNotAfter ?? (expiredDsc ? DateTime.utc(2015, 1, 1) : DateTime.utc(2032, 12, 31));

    final algIdSeq = _algorithmIdentifierForSpec(signatureSpec);

    // 6. Build self-signed CSCA certificate
    final cscaTbs = ASN1Sequence(elements: [
      ASN1Object.fromBytes(_encodeBerTlv([0xA0], ASN1Integer(BigInt.from(2)).encode())),
      ASN1Integer(cscaSerial ?? BigInt.from(1)),
      algIdSeq,
      cscaDn,
      ASN1Sequence(elements: [ASN1UtcTime(effCscaNotBefore), ASN1UtcTime(effCscaNotAfter)]),
      cscaDn,
      keys.cscaSpkiSeq,
    ]);
    final cscaTbsBytes = cscaTbs.encode();
    final cscaSelfSig = _signData(cscaTbsBytes, keys.cscaPrivate, signatureSpec);
    final cscaCertBytes = ASN1Sequence(elements: [
      cscaTbs,
      _algorithmIdentifierForSpec(signatureSpec),
      ASN1BitString(stringValues: cscaSelfSig),
    ]).encode();

    // 7. Build DSC certificate signed by CSCA (mendukung X.509 v3 [0] dan X.509 v1)
    final dscTbsElements = <ASN1Object>[
      if (!useX509V1Dsc)
        ASN1Object.fromBytes(_encodeBerTlv([0xA0], ASN1Integer(BigInt.from(2)).encode())),
      ASN1Integer(BigInt.parse('1029384756', radix: 16)),
      _algorithmIdentifierForSpec(signatureSpec),
      cscaDn,
      ASN1Sequence(elements: [ASN1UtcTime(effDscNotBefore), ASN1UtcTime(effDscNotAfter)]),
      dscDn,
      keys.dscSpkiSeq,
    ];
    final dscTbs = ASN1Sequence(elements: dscTbsElements);
    final dscTbsBytes = dscTbs.encode();
    var dscCertSig = _signData(dscTbsBytes, keys.cscaPrivate, signatureSpec);
    if (corruptDscCertSignature && dscCertSig.isNotEmpty) {
      dscCertSig = Uint8List.fromList(dscCertSig);
      dscCertSig[dscCertSig.length - 1] ^= 0xFF;
    }
    final dscCertSeq = ASN1Sequence(elements: [
      dscTbs,
      _algorithmIdentifierForSpec(signatureSpec),
      ASN1BitString(stringValues: dscCertSig),
    ]);
    final dscCertBytes = dscCertSeq.encode();

    // 8. Sign DER(SET(signedAttrs)) using DSC private key
    Uint8List effectiveSodSig;
    if (emptySignature) {
      effectiveSodSig = Uint8List(0);
    } else {
      effectiveSodSig = _signData(signedAttrsDerForSigning, keys.dscPrivate, signatureSpec);
      if (corruptSignature && effectiveSodSig.isNotEmpty) {
        effectiveSodSig = Uint8List.fromList(effectiveSodSig);
        effectiveSodSig[effectiveSodSig.length - 1] ^= 0xFF;
      }
    }

    // 9. SignedData (menggunakan [0] EXPLICIT 0xA0 untuk encapContentInfo & [0] IMPLICIT untuk certificates)
    final certsTagA0 = ASN1Object.fromBytes(_encodeBerTlv([0xA0], dscCertBytes));
    final encapExplicit0 = ASN1Object.fromBytes(
      _encodeBerTlv([0xA0], ASN1OctetString(octets: ldsBytes).encode()),
    );
    final signedData = ASN1Sequence(elements: [
      ASN1Integer(BigInt.from(3)),
      ASN1Set(elements: [
        ASN1Sequence(elements: [
          ASN1ObjectIdentifier.fromIdentifierString(ldsHashOid),
          ASN1Null(),
        ]),
      ]),
      ASN1Sequence(elements: [
        ASN1ObjectIdentifier.fromIdentifierString(SodParser.oidLdsSecurityObject),
        encapExplicit0,
      ]),
      certsTagA0,
      ASN1Set(elements: [
        ASN1Sequence(elements: [
          ASN1Integer(BigInt.one),
          ASN1Sequence(elements: [
            cscaDn,
            ASN1Integer(BigInt.parse('1029384756', radix: 16)),
          ]),
          ASN1Sequence(elements: [
            ASN1ObjectIdentifier.fromIdentifierString(SodParser.oidSha256),
            ASN1Null(),
          ]),
          signedAttrsImplicit,
          _algorithmIdentifierForSpec(signatureSpec),
          ASN1OctetString(octets: effectiveSodSig),
        ]),
      ]),
    ]);

    // 10. ContentInfo dengan wrapper [0] EXPLICIT + outer Tag 0x77
    final contentInfoExplicit0 = ASN1Object.fromBytes(
      _encodeBerTlv([0xA0], signedData.encode()),
    );
    final contentInfo = ASN1Sequence(elements: [
      ASN1ObjectIdentifier.fromIdentifierString(SodParser.oidSignedData),
      contentInfoExplicit0,
    ]);
    final ciEncoded = contentInfo.encode();

    return SodTestSpecimen(
      sodBytes: _encodeBerTlv([0x77], ciEncoded),
      cscaDerBytes: cscaCertBytes,
      dscDerBytes: dscCertBytes,
    );
  }

  /// Helper ringkas kompatibel balik yang mengembalikan byte EF.SOD dari [createSodSpecimen].
  static Uint8List createSodBinary({
    required Uint8List dg1Bytes,
    Uint8List? dg2Bytes,
    String countryCode = 'UTO',
    SodSignatureSpec signatureSpec = SodSignatureSpec.ecdsaP256Sha256,
    bool corruptDgHash = false,
    bool corruptSignature = false,
    bool expiredDsc = false,
  }) {
    return createSodSpecimen(
      dg1Bytes: dg1Bytes,
      dg2Bytes: dg2Bytes,
      countryCode: countryCode,
      signatureSpec: signatureSpec,
      corruptDgHash: corruptDgHash,
      corruptSignature: corruptSignature,
      expiredDsc: expiredDsc,
    ).sodBytes;
  }

  static ASN1Sequence _buildDn({
    required String countryCode,
    required String commonName,
    required String organization,
  }) {
    return ASN1Sequence(elements: [
      ASN1Set(elements: [
        ASN1Sequence(elements: [
          ASN1ObjectIdentifier.fromIdentifierString('2.5.4.6'),
          ASN1PrintableString(stringValue: countryCode),
        ]),
      ]),
      ASN1Set(elements: [
        ASN1Sequence(elements: [
          ASN1ObjectIdentifier.fromIdentifierString('2.5.4.10'),
          ASN1PrintableString(stringValue: organization),
        ]),
      ]),
      ASN1Set(elements: [
        ASN1Sequence(elements: [
          ASN1ObjectIdentifier.fromIdentifierString('2.5.4.3'),
          ASN1PrintableString(stringValue: commonName),
        ]),
      ]),
    ]);
  }

  static ASN1Sequence _algorithmIdentifierForSpec(SodSignatureSpec spec) {
    switch (spec) {
      case SodSignatureSpec.ecdsaP256Sha256:
      case SodSignatureSpec.ecdsaBrainpoolP256Sha256:
        return ASN1Sequence(elements: [
          ASN1ObjectIdentifier.fromIdentifierString(SodParser.oidEcdsaWithSha256),
        ]);
      case SodSignatureSpec.rsa2048Pkcs1Sha256:
        return ASN1Sequence(elements: [
          ASN1ObjectIdentifier.fromIdentifierString(SodParser.oidSha256WithRsa),
          ASN1Null(),
        ]);
      case SodSignatureSpec.rsa2048PssSha256:
        final sha256Alg = ASN1Sequence(elements: [
          ASN1ObjectIdentifier.fromIdentifierString(SodParser.oidSha256),
          ASN1Null(),
        ]);
        final mgf1Seq = ASN1Sequence(elements: [
          ASN1ObjectIdentifier.fromIdentifierString(X509CryptoHelper.oidMgf1),
          sha256Alg,
        ]);
        final pssParams = ASN1Sequence(elements: [
          ASN1Object.fromBytes(_encodeBerTlv([0xA0], sha256Alg.encode())),
          ASN1Object.fromBytes(_encodeBerTlv([0xA1], mgf1Seq.encode())),
          ASN1Object.fromBytes(_encodeBerTlv([0xA2], ASN1Integer(BigInt.from(32)).encode())),
        ]);
        return ASN1Sequence(elements: [
          ASN1ObjectIdentifier.fromIdentifierString(SodParser.oidRsassaPss),
          pssParams,
        ]);
    }
  }

  static Uint8List _signData(
    Uint8List data,
    AsymmetricKey privateKey,
    SodSignatureSpec spec,
  ) {
    switch (spec) {
      case SodSignatureSpec.ecdsaP256Sha256:
      case SodSignatureSpec.ecdsaBrainpoolP256Sha256:
        final signer = ECDSASigner(SHA256Digest())
          ..init(
            true,
            ParametersWithRandom(
              PrivateKeyParameter<ECPrivateKey>(privateKey as ECPrivateKey),
              _deterministicRandom(),
            ),
          );
        final sig = signer.generateSignature(data) as ECSignature;
        return ASN1Sequence(elements: [
          ASN1Integer(sig.r),
          ASN1Integer(sig.s),
        ]).encode();
      case SodSignatureSpec.rsa2048Pkcs1Sha256:
        final signer = RSASigner(SHA256Digest(), '0609608648016503040201')
          ..init(true, PrivateKeyParameter<RSAPrivateKey>(privateKey as RSAPrivateKey));
        return signer.generateSignature(data).bytes;
      case SodSignatureSpec.rsa2048PssSha256:
        final signer = PSSSigner(RSAEngine(), SHA256Digest(), SHA256Digest())
          ..init(
            true,
            ParametersWithSaltConfiguration(
              PrivateKeyParameter<RSAPrivateKey>(privateKey as RSAPrivateKey),
              _deterministicRandom(),
              32,
            ),
          );
        return signer.generateSignature(data).bytes;
    }
  }
}

class _FixtureKeyBundle {
  final AsymmetricKey cscaPrivate;
  final ASN1Sequence cscaSpkiSeq;
  final AsymmetricKey dscPrivate;
  final ASN1Sequence dscSpkiSeq;

  const _FixtureKeyBundle({
    required this.cscaPrivate,
    required this.cscaSpkiSeq,
    required this.dscPrivate,
    required this.dscSpkiSeq,
  });
}

class _FixtureKeyCache {
  static final Map<SodSignatureSpec, _FixtureKeyBundle> _cache = {};

  static _FixtureKeyBundle getPair(SodSignatureSpec spec) {
    return _cache.putIfAbsent(spec, () => _generate(spec));
  }

  static _FixtureKeyBundle _generate(SodSignatureSpec spec) {
    if (spec == SodSignatureSpec.rsa2048Pkcs1Sha256 || spec == SodSignatureSpec.rsa2048PssSha256) {
      final cscaPair = _genRsaPair(0x11);
      final dscPair = _genRsaPair(0x22);
      return _FixtureKeyBundle(
        cscaPrivate: cscaPair.privateKey,
        cscaSpkiSeq: _rsaSpki(cscaPair.publicKey),
        dscPrivate: dscPair.privateKey,
        dscSpkiSeq: _rsaSpki(dscPair.publicKey),
      );
    }

    final curveOid = spec == SodSignatureSpec.ecdsaBrainpoolP256Sha256
        ? '1.3.36.3.3.2.8.1.1.7'
        : '1.2.840.10045.3.1.7';
    final domain = X509CryptoHelper.ecDomainParametersFromOid(curveOid);
    final cscaPair = _genEcPair(domain, 0x33);
    final dscPair = _genEcPair(domain, 0x44);
    return _FixtureKeyBundle(
      cscaPrivate: cscaPair.privateKey,
      cscaSpkiSeq: _ecSpki(cscaPair.publicKey, curveOid),
      dscPrivate: dscPair.privateKey,
      dscSpkiSeq: _ecSpki(dscPair.publicKey, curveOid),
    );
  }

  static AsymmetricKeyPair<RSAPublicKey, RSAPrivateKey> _genRsaPair(int seedByte) {
    final gen = RSAKeyGenerator()
      ..init(
        ParametersWithRandom(
          RSAKeyGeneratorParameters(BigInt.from(65537), 2048, 64),
          _deterministicRandom(seedByte),
        ),
      );
    final pair = gen.generateKeyPair();
    return AsymmetricKeyPair<RSAPublicKey, RSAPrivateKey>(
      pair.publicKey as RSAPublicKey,
      pair.privateKey as RSAPrivateKey,
    );
  }

  static AsymmetricKeyPair<ECPublicKey, ECPrivateKey> _genEcPair(
    ECDomainParameters domain,
    int seedByte,
  ) {
    final gen = ECKeyGenerator()
      ..init(
        ParametersWithRandom(
          ECKeyGeneratorParameters(domain),
          _deterministicRandom(seedByte),
        ),
      );
    final pair = gen.generateKeyPair();
    return AsymmetricKeyPair<ECPublicKey, ECPrivateKey>(
      pair.publicKey as ECPublicKey,
      pair.privateKey as ECPrivateKey,
    );
  }

  static ASN1Sequence _rsaSpki(RSAPublicKey key) {
    final rsaPubBytes = ASN1Sequence(elements: [
      ASN1Integer(key.modulus!),
      ASN1Integer(key.publicExponent!),
    ]).encode();
    return ASN1Sequence(elements: [
      ASN1Sequence(elements: [
        ASN1ObjectIdentifier.fromIdentifierString(X509CryptoHelper.oidRsaEncryption),
        ASN1Null(),
      ]),
      ASN1BitString(stringValues: rsaPubBytes),
    ]);
  }

  static ASN1Sequence _ecSpki(ECPublicKey key, String curveOid) {
    return ASN1Sequence(elements: [
      ASN1Sequence(elements: [
        ASN1ObjectIdentifier.fromIdentifierString(X509CryptoHelper.oidEcPublicKey),
        ASN1ObjectIdentifier.fromIdentifierString(curveOid),
      ]),
      ASN1BitString(stringValues: key.Q!.getEncoded(false)),
    ]);
  }
}

SecureRandom _deterministicRandom([int seedByte = 0x5A]) {
  final rng = FortunaRandom();
  final random = Random(seedByte);
  final seed = Uint8List.fromList(List.generate(32, (_) => random.nextInt(256)));
  rng.seed(KeyParameter(seed));
  return rng;
}
