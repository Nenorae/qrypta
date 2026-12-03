// lib/src/features/authentication/data/nfc/dg2_parser.dart

import 'dart:typed_data';
import 'package:qrypta/src/core/error/app_failure.dart';
import 'package:qrypta/src/features/authentication/data/nfc/apdu_service.dart';

/// Format gambar wajah biometrik yang didukung oleh standar ICAO Doc 9303 Part 10 / ISO 19794-5.
enum PassportFaceImageFormat {
  jpeg,
  jpeg2000Jp2,
  jpeg2000Codestream,
  unknown;

  String get label {
    switch (this) {
      case PassportFaceImageFormat.jpeg:
        return 'JPEG';
      case PassportFaceImageFormat.jpeg2000Jp2:
        return 'JPEG 2000 (JP2)';
      case PassportFaceImageFormat.jpeg2000Codestream:
        return 'JPEG 2000 (J2K)';
      case PassportFaceImageFormat.unknown:
        return 'Unknown';
    }
  }

  bool get isJpeg2000 =>
      this == PassportFaceImageFormat.jpeg2000Jp2 ||
      this == PassportFaceImageFormat.jpeg2000Codestream;
}

/// Hasil ekstraksi Biometric Data Group 2 (EF.DG2) dari chip e-Passport.
class ParsedDg2 {
  final Uint8List rawImageBytes;
  final PassportFaceImageFormat imageFormat;
  final int? width;
  final int? height;
  final int bdbSizeBytes;
  final int imageDataTypeCode;

  const ParsedDg2({
    required this.rawImageBytes,
    required this.imageFormat,
    this.width,
    this.height,
    required this.bdbSizeBytes,
    required this.imageDataTypeCode,
  });
}

/// Parser BER-TLV EF.DG2 (Tag 0x75 -> 0x7F61 -> 0x7F60 -> 0x5F2E/0x7F2E)
/// dan Biometric Data Block (BDB) standar ISO/IEC 19794-5 (Facial Image Data).
class Dg2Parser {
  static const int _tagDg2 = 0x75;
  static const int _tagBiometricInfoGroup = 0x7F61;
  static const int _tagBiometricInfoTemplate = 0x7F60;
  static const int _tagBiometricHeaderTemplate = 0xA1;
  static const int _tagBdbPrimitive = 0x5F2E;
  static const int _tagBdbConstructed = 0x7F2E;

  /// Mem-parsing byte mentah [rawDg2] menjadi objek [ParsedDg2] berisi payload gambar wajah.
  /// Melempar [ValidationFailure] jika struktur TLV atau header ISO 19794-5 tidak sah.
  static ParsedDg2 parse(Uint8List rawDg2) {
    if (rawDg2.isEmpty) {
      throw const ValidationFailure('Byte EF.DG2 chip paspor kosong');
    }

    final outerTlv = ApduService.parseBerTlv(rawDg2, 0);
    if (outerTlv == null || outerTlv.tag != _tagDg2) {
      throw const ValidationFailure('Format EF.DG2 tidak valid (Tag 0x75 tidak ditemukan)');
    }

    final bdbBytes = _extractPrimaryFacialBdb(outerTlv.value);
    if (bdbBytes == null || bdbBytes.isEmpty) {
      throw const ValidationFailure('Blok data biometrik (Tag 5F2E/7F2E) tidak ditemukan di dalam EF.DG2');
    }

    return _parseIso19794Part5Bdb(bdbBytes);
  }

  /// Mengekstrak BDB wajah utama dari isi Tag 0x75 (0x7F61 -> 0x7F60 -> 0x5F2E/0x7F2E).
  static Uint8List? _extractPrimaryFacialBdb(Uint8List dg2Content) {
    int idx = 0;
    final List<Uint8List> templateBlocks = [];

    while (idx < dg2Content.length) {
      final tlv = ApduService.parseBerTlv(dg2Content, idx);
      if (tlv == null) break;
      if (tlv.tag == _tagBiometricInfoGroup) {
        int innerIdx = 0;
        while (innerIdx < tlv.value.length) {
          final child = ApduService.parseBerTlv(tlv.value, innerIdx);
          if (child == null) break;
          if (child.tag == _tagBiometricInfoTemplate) {
            templateBlocks.add(child.value);
          }
          innerIdx += child.totalLength;
        }
      } else if (tlv.tag == _tagBiometricInfoTemplate) {
        // Toleransi jika chip langsung membungkus 0x7F60 di bawah 0x75
        templateBlocks.add(tlv.value);
      }
      idx += tlv.totalLength;
    }

    if (templateBlocks.isEmpty) {
      return null;
    }

    Uint8List? fallbackBdb;
    for (final template in templateBlocks) {
      int tIdx = 0;
      bool isFacial = false;
      bool hasBiometricType = false;
      Uint8List? bdb;

      while (tIdx < template.length) {
        final elem = ApduService.parseBerTlv(template, tIdx);
        if (elem == null) break;

        if (elem.tag == _tagBiometricHeaderTemplate) {
          final typeCheck = _inspectBhtBiometricType(elem.value);
          hasBiometricType = typeCheck.hasType;
          isFacial = typeCheck.isFacial;
        } else if (elem.tag == _tagBdbPrimitive || elem.tag == _tagBdbConstructed) {
          bdb = elem.value;
        }
        tIdx += elem.totalLength;
      }

      if (bdb != null && bdb.isNotEmpty) {
        if (isFacial) return bdb;
        if (!hasBiometricType && fallbackBdb == null) {
          fallbackBdb = bdb;
        }
        fallbackBdb ??= bdb;
      }
    }

    return fallbackBdb;
  }

  static ({bool hasType, bool isFacial}) _inspectBhtBiometricType(Uint8List bhtBytes) {
    int idx = 0;
    while (idx < bhtBytes.length) {
      final elem = ApduService.parseBerTlv(bhtBytes, idx);
      if (elem == null) break;
      if (elem.tag == 0x81 && elem.value.isNotEmpty) {
        // ICAO 9303: 0x02 = Facial image
        final bool facial = elem.value.any((b) => (b & 0x02) != 0);
        return (hasType: true, isFacial: facial);
      }
      idx += elem.totalLength;
    }
    return (hasType: false, isFacial: false);
  }

  /// Mem-parsing Biometric Data Block (BDB) berformat ISO/IEC 19794-5 ("FAC\0").
  static ParsedDg2 _parseIso19794Part5Bdb(Uint8List bdb) {
    // Minimal header: 14 (Facial Record Header) + 20 (Facial Info) + 12 (Image Info) = 46 bytes
    if (bdb.length < 46) {
      throw ValidationFailure(
        'Ukuran BDB EF.DG2 terlalu pendek (${bdb.length} byte, minimal 46 byte ISO 19794-5)',
      );
    }

    // Verifikasi Magic Header "FAC\0" (0x46 0x41 0x43 0x00)
    if (bdb[0] != 0x46 || bdb[1] != 0x41 || bdb[2] != 0x43 || bdb[3] != 0x00) {
      throw const ValidationFailure(
        'Header Biometric Data Block (BDB) EF.DG2 tidak diawali magic ISO 19794-5 (FAC\\0)',
      );
    }

    // Facial Information Block (mulai offset 14):
    // Byte 18..19 = Number of Feature Points (uint16 big-endian)
    final int numFeaturePoints = (bdb[18] << 8) | bdb[19];
    final int imageInfoOffset = 34 + (numFeaturePoints * 8);
    final int imageDataOffset = imageInfoOffset + 12;

    if (numFeaturePoints > 1000 || imageDataOffset >= bdb.length) {
      throw ValidationFailure(
        'Offset data gambar ISO 19794-5 tidak valid (featurePoints=$numFeaturePoints, len=${bdb.length})',
      );
    }

    // Image Information Block (12 byte mulai imageInfoOffset):
    // +1: Image Data Type (0x00 = JPEG, 0x01 = JPEG 2000)
    // +2..3: Width (uint16 BE)
    // +4..5: Height (uint16 BE)
    final int imageDataType = bdb[imageInfoOffset + 1];
    final int parsedWidth = (bdb[imageInfoOffset + 2] << 8) | bdb[imageInfoOffset + 3];
    final int parsedHeight = (bdb[imageInfoOffset + 4] << 8) | bdb[imageInfoOffset + 5];

    Uint8List candidateImage = bdb.sublist(imageDataOffset);
    PassportFaceImageFormat detectedFormat = detectImageFormat(candidateImage);

    // Toleransi offset vendor chip (hanya di dalam BDB setelah FAC\0 terkonfirmasi)
    if (detectedFormat == PassportFaceImageFormat.unknown) {
      final found = _findImageMagicOffset(bdb, startOffset: 14);
      if (found != null) {
        candidateImage = bdb.sublist(found.offset);
        detectedFormat = found.format;
      }
    }

    if (detectedFormat == PassportFaceImageFormat.unknown || candidateImage.isEmpty) {
      throw ValidationFailure(
        'Payload gambar wajah EF.DG2 tidak memiliki signature JPEG atau JPEG 2000 yang valid (typeCode=$imageDataType)',
      );
    }

    return ParsedDg2(
      rawImageBytes: candidateImage,
      imageFormat: detectedFormat,
      width: parsedWidth > 0 ? parsedWidth : null,
      height: parsedHeight > 0 ? parsedHeight : null,
      bdbSizeBytes: bdb.length,
      imageDataTypeCode: imageDataType,
    );
  }

  /// Mendeteksi format gambar secara deterministik berdasarkan magic bytes.
  static PassportFaceImageFormat detectImageFormat(Uint8List bytes) {
    // 1. JPEG: FF D8 FF
    if (bytes.length >= 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) {
      return PassportFaceImageFormat.jpeg;
    }

    // 2. JPEG 2000 JP2 container: 00 00 00 0C 6A 50 20 20 (Signature Box)
    if (bytes.length >= 12 &&
        bytes[0] == 0x00 &&
        bytes[1] == 0x00 &&
        bytes[2] == 0x00 &&
        bytes[3] == 0x0C &&
        bytes[4] == 0x6A &&
        bytes[5] == 0x50 &&
        bytes[6] == 0x20 &&
        bytes[7] == 0x20) {
      return PassportFaceImageFormat.jpeg2000Jp2;
    }

    // 3. JPEG 2000 Codestream (J2K / J2C): FF 4F FF 51 (SOC + SIZ)
    if (bytes.length >= 4 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0x4F &&
        bytes[2] == 0xFF &&
        bytes[3] == 0x51) {
      return PassportFaceImageFormat.jpeg2000Codestream;
    }

    return PassportFaceImageFormat.unknown;
  }

  static ({int offset, PassportFaceImageFormat format})? _findImageMagicOffset(
    Uint8List bdb, {
    required int startOffset,
  }) {
    final int maxScan = bdb.length < 512 ? bdb.length : 512;
    for (int i = startOffset; i < maxScan; i++) {
      final slice = bdb.sublist(i);
      final fmt = detectImageFormat(slice);
      if (fmt != PassportFaceImageFormat.unknown) {
        return (offset: i, format: fmt);
      }
    }
    return null;
  }
}
