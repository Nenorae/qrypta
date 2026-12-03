// lib/src/features/authentication/domain/models/nfc_passport_models.dart

import 'dart:typed_data';
import 'package:qrypta/src/core/utils/mrz_parser.dart';
import 'package:qrypta/src/features/authentication/data/nfc/dg2_parser.dart';

/// Tahapan status pembacaan chip NFC e-Passport secara riil (Phase 8.1 #5).
/// Menggantikan timer delay animasi palsu di ScrNfc.
enum NfcReadStage {
  idle,
  checkingHardware,
  waitingForPassport,
  establishingSecureChannel,
  readingEfCom,
  readingDg1,
  readingDg2,
  readingEfSod,
  completed,
  error;

  String get humanReadableDescription {
    switch (this) {
      case NfcReadStage.idle:
        return 'Ready to scan ePassport';
      case NfcReadStage.checkingHardware:
        return 'Checking NFC hardware status...';
      case NfcReadStage.waitingForPassport:
        return 'Hold passport firmly against phone NFC area';
      case NfcReadStage.establishingSecureChannel:
        return 'Establishing secure channel (BAC/PACE)...';
      case NfcReadStage.readingEfCom:
        return 'Reading elementary file directory (EF.COM)...';
      case NfcReadStage.readingDg1:
        return 'Reading passport MRZ data (DG1)...';
      case NfcReadStage.readingDg2:
        return 'Reading passport portrait photo (DG2)...';
      case NfcReadStage.readingEfSod:
        return 'Reading signed security object (EF.SOD)...';
      case NfcReadStage.completed:
        return 'Passport chip read successfully!';
      case NfcReadStage.error:
        return 'Passport chip read error';
    }
  }

  double get progressFraction {
    switch (this) {
      case NfcReadStage.idle:
        return 0.0;
      case NfcReadStage.checkingHardware:
        return 0.05;
      case NfcReadStage.waitingForPassport:
        return 0.15;
      case NfcReadStage.establishingSecureChannel:
        return 0.30;
      case NfcReadStage.readingEfCom:
        return 0.40;
      case NfcReadStage.readingDg1:
        return 0.50;
      case NfcReadStage.readingDg2:
        return 0.72;
      case NfcReadStage.readingEfSod:
        return 0.92;
      case NfcReadStage.completed:
        return 1.0;
      case NfcReadStage.error:
        return 0.0;
    }
  }
}

/// Status hasil verifikasi kriptografis Passive Authentication (ICAO Doc 9303 Part 10 & Phase 8.2).
enum PassiveAuthStatus {
  /// Seluruh hash Data Group cocok dengan EF.SOD, signature DSC sah, dan CSCA terverifikasi di Master List.
  genuine,

  /// Salah satu atau lebih hash DG (mis. DG1) tidak cocok dengan hash list di LDSSecurityObject (termodifikasi).
  hashMismatch,

  /// Tanda tangan digital EF.SOD tidak dapat diverifikasi menggunakan kunci publik DSC.
  signatureInvalid,

  /// Sertifikat penandatangan dokumen (DSC) telah kedaluwarsa atau belum berlaku.
  expiredDsc,

  /// Hash dan signature valid secara matematis, namun root CSCA negara penerbit tidak ditemukan di trust store lokal.
  /// Ditampilkan jujur sesuai spesifikasi Phase 8.2 tanpa memalsukan status verifikasi otoritas.
  unverifiedNoTrustAnchor,

  /// Struktur ASN.1 CMS SignedData rusak atau tidak dapat di-parse.
  parseError;

  bool get isGenuine => this == PassiveAuthStatus.genuine;
  bool get isTampered => this == PassiveAuthStatus.hashMismatch || this == PassiveAuthStatus.signatureInvalid;
}

/// Hasil verifikasi Passive Authentication (PA) lengkap (Phase 8.2 #5).
class PassiveAuthResult {
  final bool isValid;
  final PassiveAuthStatus status;
  final List<String> reasons;
  final String issuingCountry;
  final String dscSubject;
  final String dscIssuer;
  final String dscSerial;
  final String hashAlgorithm;
  final String signatureAlgorithm;
  final Map<int, bool> dgHashesMatched;
  final String? cscaCountry;

  const PassiveAuthResult({
    required this.isValid,
    required this.status,
    required this.reasons,
    required this.issuingCountry,
    required this.dscSubject,
    required this.dscIssuer,
    required this.dscSerial,
    required this.hashAlgorithm,
    required this.signatureAlgorithm,
    required this.dgHashesMatched,
    this.cscaCountry,
  });

  bool get isGenuine => status == PassiveAuthStatus.genuine;
  bool get isTampered => status.isTampered;
  bool get hasTrustAnchor => status != PassiveAuthStatus.unverifiedNoTrustAnchor;

  Map<String, dynamic> toJson() {
    return {
      'isValid': isValid,
      'status': status.name,
      'reasons': reasons,
      'issuingCountry': issuingCountry,
      'dscSubject': dscSubject,
      'dscIssuer': dscIssuer,
      'dscSerial': dscSerial,
      'hashAlgorithm': hashAlgorithm,
      'signatureAlgorithm': signatureAlgorithm,
      'dgHashesMatched': dgHashesMatched.map((k, v) => MapEntry(k.toString(), v)),
      'cscaCountry': cscaCountry,
    };
  }

  @override
  String toString() =>
      'PassiveAuthResult(status: ${status.name}, country: $issuingCountry, dscSerial: $dscSerial, valid: $isValid)';
}

/// Data terpadu hasil pembacaan chip e-Passport fisik (Phase 8.1, Fase 1 & Fase 2 DG2).
class PassportChipData {
  final String ldsVersion;
  final List<int> dataGroupsPresent;
  final bool efComParsed;
  final Uint8List rawDg1;
  final Uint8List? rawDg2;
  final Uint8List rawEfSod;
  final MrzParseResult chipMrz;
  final PassiveAuthResult passiveAuth;
  final int readDurationMs;
  final Uint8List? rawFaceImageBytes;
  final Uint8List? displayableFaceImageBytes;
  final PassportFaceImageFormat faceImageFormat;
  final int? faceWidth;
  final int? faceHeight;
  final String? faceDecodeError;

  const PassportChipData({
    required this.ldsVersion,
    required this.dataGroupsPresent,
    this.efComParsed = true,
    required this.rawDg1,
    this.rawDg2,
    required this.rawEfSod,
    required this.chipMrz,
    required this.passiveAuth,
    required this.readDurationMs,
    this.rawFaceImageBytes,
    this.displayableFaceImageBytes,
    this.faceImageFormat = PassportFaceImageFormat.unknown,
    this.faceWidth,
    this.faceHeight,
    this.faceDecodeError,
  });

  int get dg2ByteLength => rawDg2?.length ?? 0;

  bool get hasDisplayableFacePhoto =>
      displayableFaceImageBytes != null && displayableFaceImageBytes!.isNotEmpty;

  Map<String, dynamic> toJson() {
    return {
      'ldsVersion': ldsVersion,
      'dataGroupsPresent': dataGroupsPresent,
      'efComParsed': efComParsed,
      'dg2ByteLength': dg2ByteLength,
      'faceImageFormat': faceImageFormat.label,
      'hasDisplayableFacePhoto': hasDisplayableFacePhoto,
      if (faceWidth != null) 'faceWidth': faceWidth,
      if (faceHeight != null) 'faceHeight': faceHeight,
      if (faceDecodeError != null) 'faceDecodeError': faceDecodeError,
      'chipMrz': {
        'documentNumber': chipMrz.documentNumber,
        'nationality': chipMrz.nationality,
        'dob': chipMrz.birthDateFormatted,
        'expiry': chipMrz.expiryDateFormatted,
        'fullName': chipMrz.fullName,
      },
      'passiveAuth': passiveAuth.toJson(),
      'readDurationMs': readDurationMs,
    };
  }
}

/// Metadata protokol Supplemental Access Control (PACE / SAC) dari EF.CardAccess (ICAO Doc 9303 Part 11).
class PaceInfo {
  final bool paceSupported;
  final bool paceRequired;
  final String protocolDescription;
  final String protocolOid;
  final Uint8List? rawOidBytes;
  final int version;
  final int? parameterId;
  final List<PaceInfo> allMechanisms;

  const PaceInfo({
    required this.paceSupported,
    required this.paceRequired,
    required this.protocolDescription,
    this.protocolOid = '',
    this.rawOidBytes,
    this.version = 2,
    this.parameterId,
    this.allMechanisms = const [],
  });

  bool get isSupportedEcdhGmAes =>
      protocolOid == '0.4.0.127.0.7.2.2.4.2.2' ||
      protocolOid == '0.4.0.127.0.7.2.2.4.2.3' ||
      protocolOid == '0.4.0.127.0.7.2.2.4.2.4';

  /// Memilih mekanisme PACE terbaik yang didukung (prioritas ECDH-GM-AES-256/192/128).
  PaceInfo get preferredMechanism {
    if (allMechanisms.isEmpty) return this;
    const priority = [
      '0.4.0.127.0.7.2.2.4.2.4', // ECDH-GM-AES-CBC-CMAC-256
      '0.4.0.127.0.7.2.2.4.2.3', // ECDH-GM-AES-CBC-CMAC-192
      '0.4.0.127.0.7.2.2.4.2.2', // ECDH-GM-AES-CBC-CMAC-128
    ];
    for (final oid in priority) {
      for (final mech in allMechanisms) {
        if (mech.protocolOid == oid) return mech;
      }
    }
    return allMechanisms.first;
  }

  /// Deteksi keberadaan dan parameter lengkap OID id-PACE (0.4.0.127.0.7.2.2.4)
  /// di dalam file EF.CardAccess (`SecurityInfos ::= SET OF SecurityInfo`).
  static PaceInfo? parseFromBytes(Uint8List bytes) {
    if (bytes.isEmpty) return null;

    final parsedMechanisms = _parseSecurityInfosAsn1(bytes);
    if (parsedMechanisms.isNotEmpty) {
      final primary = PaceInfo(
        paceSupported: true,
        paceRequired: true,
        protocolDescription: parsedMechanisms.first.protocolDescription,
        protocolOid: parsedMechanisms.first.protocolOid,
        rawOidBytes: parsedMechanisms.first.rawOidBytes,
        version: parsedMechanisms.first.version,
        parameterId: parsedMechanisms.first.parameterId,
        allMechanisms: parsedMechanisms,
      ).preferredMechanism;

      return PaceInfo(
        paceSupported: true,
        paceRequired: true,
        protocolDescription: primary.protocolDescription,
        protocolOid: primary.protocolOid,
        rawOidBytes: primary.rawOidBytes,
        version: primary.version,
        parameterId: primary.parameterId,
        allMechanisms: parsedMechanisms,
      );
    }

    // Fallback pemindaian byte OID id-PACE: 04 00 7F 00 07 02 02 04 (0.4.0.127.0.7.2.2.4)
    final paceOidPrefix = [0x04, 0x00, 0x7F, 0x00, 0x07, 0x02, 0x02, 0x04];
    int foundIndex = -1;

    for (int i = 0; i <= bytes.length - paceOidPrefix.length; i++) {
      bool match = true;
      for (int j = 0; j < paceOidPrefix.length; j++) {
        if (bytes[i + j] != paceOidPrefix[j]) {
          match = false;
          break;
        }
      }
      if (match) {
        foundIndex = i;
        break;
      }
    }

    if (foundIndex == -1) {
      return null;
    }

    final nextIndex = foundIndex + paceOidPrefix.length;
    Uint8List? rawOid;
    String oidStr = '0.4.0.127.0.7.2.2.4';
    String desc = 'PACE (ICAO Doc 9303 SAC)';
    if (nextIndex + 1 < bytes.length) {
      final t1 = bytes[nextIndex];
      final t2 = bytes[nextIndex + 1];
      rawOid = Uint8List.fromList([...paceOidPrefix, t1, t2]);
      oidStr = '0.4.0.127.0.7.2.2.4.$t1.$t2';
      desc = _describePaceSuffix(t1, t2);
    }

    return PaceInfo(
      paceSupported: true,
      paceRequired: true,
      protocolDescription: desc,
      protocolOid: oidStr,
      rawOidBytes: rawOid,
    );
  }

  static List<PaceInfo> _parseSecurityInfosAsn1(Uint8List bytes) {
    final results = <PaceInfo>[];
    final outer = _readSingleTlv(bytes, 0);
    if (outer == null || (outer.tag != 0x31 && outer.tag != 0x30)) {
      return results;
    }

    const pacePrefix = [0x04, 0x00, 0x7F, 0x00, 0x07, 0x02, 0x02, 0x04];
    int offset = 0;
    final setPayload = outer.value;
    while (offset < setPayload.length) {
      final seq = _readSingleTlv(setPayload, offset);
      if (seq == null) break;
      offset += seq.totalLength;
      if (seq.tag != 0x30) continue;

      final seqPayload = seq.value;
      final oidTlv = _readSingleTlv(seqPayload, 0);
      if (oidTlv == null || oidTlv.tag != 0x06) continue;
      final oidVal = oidTlv.value;
      if (oidVal.length != 10) continue;
      bool matchesPrefix = true;
      for (int i = 0; i < pacePrefix.length; i++) {
        if (oidVal[i] != pacePrefix[i]) {
          matchesPrefix = false;
          break;
        }
      }
      if (!matchesPrefix) continue;

      final mapping = oidVal[8];
      final cipher = oidVal[9];
      if (mapping == 0) continue;

      int innerOffset = oidTlv.totalLength;
      final verTlv = _readSingleTlv(seqPayload, innerOffset);
      if (verTlv == null || verTlv.tag != 0x02 || verTlv.value.isEmpty) continue;
      final version = _decodeSignedOrUnsignedInt(verTlv.value);
      innerOffset += verTlv.totalLength;

      int? paramId;
      if (innerOffset < seqPayload.length) {
        final paramTlv = _readSingleTlv(seqPayload, innerOffset);
        if (paramTlv != null && paramTlv.tag == 0x02 && paramTlv.value.isNotEmpty) {
          paramId = _decodeSignedOrUnsignedInt(paramTlv.value);
        }
      }

      results.add(
        PaceInfo(
          paceSupported: true,
          paceRequired: true,
          protocolDescription: _describePaceSuffix(mapping, cipher),
          protocolOid: '0.4.0.127.0.7.2.2.4.$mapping.$cipher',
          rawOidBytes: Uint8List.fromList(oidVal),
          version: version,
          parameterId: paramId,
        ),
      );
    }
    return results;
  }

  static ({int tag, Uint8List value, int totalLength})? _readSingleTlv(
    Uint8List data,
    int offset,
  ) {
    if (offset >= data.length) return null;
    int tag = data[offset];
    int cursor = offset + 1;
    if ((tag & 0x1F) == 0x1F) {
      while (cursor < data.length) {
        final b = data[cursor];
        tag = (tag << 8) | b;
        cursor++;
        if ((b & 0x80) == 0) break;
      }
    }
    if (cursor >= data.length) return null;
    final firstLen = data[cursor++];
    int len;
    if (firstLen < 0x80) {
      len = firstLen;
    } else {
      final numBytes = firstLen & 0x7F;
      if (numBytes == 0 || numBytes > 3 || cursor + numBytes > data.length) {
        return null;
      }
      len = 0;
      for (int i = 0; i < numBytes; i++) {
        len = (len << 8) | data[cursor++];
      }
    }
    if (cursor + len > data.length) return null;
    return (
      tag: tag,
      value: Uint8List.sublistView(data, cursor, cursor + len),
      totalLength: (cursor + len) - offset,
    );
  }

  static int _decodeSignedOrUnsignedInt(Uint8List bytes) {
    int val = 0;
    for (final b in bytes) {
      val = (val << 8) | b;
    }
    return val;
  }

  static String _describePaceSuffix(int t1, int t2) {
    if (t1 == 0x02 && t2 == 0x02) return 'PACE-ECDH-GM-AES-CBC-CMAC-128';
    if (t1 == 0x02 && t2 == 0x03) return 'PACE-ECDH-GM-AES-CBC-CMAC-192';
    if (t1 == 0x02 && t2 == 0x04) return 'PACE-ECDH-GM-AES-CBC-CMAC-256';
    if (t1 == 0x02 && t2 == 0x01) return 'PACE-ECDH-GM-3DES-CBC-CBC';
    if (t1 == 0x04 && t2 == 0x02) return 'PACE-ECDH-IM-AES-CBC-CMAC-128';
    if (t1 == 0x04 && t2 == 0x04) return 'PACE-ECDH-IM-AES-CBC-CMAC-256';
    return 'PACE (ICAO Doc 9303 SAC)';
  }
}

