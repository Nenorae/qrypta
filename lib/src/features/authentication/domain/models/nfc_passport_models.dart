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

  const PaceInfo({
    required this.paceSupported,
    required this.paceRequired,
    required this.protocolDescription,
  });

  /// Deteksi keberadaan OID id-PACE (0.4.0.127.0.7.2.2.4) di dalam file EF.CardAccess.
  static PaceInfo? parseFromBytes(Uint8List bytes) {
    if (bytes.isEmpty) return null;

    // Pattern OID id-PACE: 04 00 7F 00 07 02 02 04 (0.4.0.127.0.7.2.2.4)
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

    String desc = 'PACE (ICAO Doc 9303 SAC)';
    final nextIndex = foundIndex + paceOidPrefix.length;
    if (nextIndex + 1 < bytes.length) {
      final t1 = bytes[nextIndex];
      final t2 = bytes[nextIndex + 1];
      if (t1 == 0x02 && t2 == 0x02) {
        desc = 'PACE-ECDH-GM-AES-CBC-CMAC-128';
      } else if (t1 == 0x02 && t2 == 0x04) {
        desc = 'PACE-ECDH-GM-AES-CBC-CMAC-256';
      } else if (t1 == 0x02 && t2 == 0x01) {
        desc = 'PACE-ECDH-GM-3DES-CBC-CBC';
      } else if (t1 == 0x04 && t2 == 0x02) {
        desc = 'PACE-ECDH-IM-AES-CBC-CMAC-128';
      }
    }

    return PaceInfo(
      paceSupported: true,
      paceRequired: true,
      protocolDescription: desc,
    );
  }
}

