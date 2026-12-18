// lib/src/features/authentication/data/nfc/nfc_passport_service.dart

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:nfc_manager/nfc_manager.dart';
import 'package:qrypta/src/core/error/app_failure.dart';
import 'package:qrypta/src/core/utils/mrz_parser.dart';
import 'package:qrypta/src/core/utils/qa_telemetry.dart';
import 'package:qrypta/src/features/authentication/data/nfc/apdu_service.dart';
import 'package:qrypta/src/features/authentication/data/nfc/bac_crypto.dart';
import 'package:qrypta/src/features/authentication/data/nfc/csca_trust_store.dart';
import 'package:qrypta/src/features/authentication/data/nfc/dg2_parser.dart';
import 'package:qrypta/src/features/authentication/data/nfc/iso_dep_transceiver.dart';
import 'package:qrypta/src/features/authentication/data/nfc/pace_service.dart';
import 'package:qrypta/src/features/authentication/data/nfc/passive_auth_service.dart';
import 'package:qrypta/src/features/authentication/data/nfc/passport_image_decoder.dart';
import 'package:qrypta/src/features/authentication/domain/models/nfc_passport_models.dart';

/// Callback untuk memantau kemajuan pembacaan chip NFC secara riil (Phase 8.1 #5).
typedef NfcProgressCallback = void Function(NfcReadStage stage, String message);

/// Service orkestrasi pembacaan chip e-Passport NFC dan Passive Authentication (Phase 8 & Fase 5 PACE).
class NfcPassportService {
  final PassiveAuthService _passiveAuthService;
  final PassportImageDecoder _imageDecoder;
  final PaceService _paceService;
  final bool _preferPace;

  NfcPassportService({
    PassiveAuthService? passiveAuthService,
    CscaTrustStore? trustStore,
    PassportImageDecoder? imageDecoder,
    PaceService? paceService,
    bool preferPace = false,
  })  : _passiveAuthService = passiveAuthService ??
            PassiveAuthService(trustStore: trustStore ?? CscaTrustStore()),
        _imageDecoder = imageDecoder ?? PassportImageDecoder(),
        _paceService = paceService ?? const PaceService(),
        _preferPace = preferPace;

  /// Memeriksa ketersediaan dan status hardware NFC pada perangkat fisik (Phase 8.1 #1).
  Future<NfcAvailability> checkHardwareAvailability() async {
    try {
      return await NfcManager.instance.checkAvailability();
    } on Object catch (e) {
      if (e is AppFailure) rethrow;
      return NfcAvailability.unsupported;
    }
  }

  /// Menjalankan sesi pembacaan chip e-Passport terautentikasi melalui transceiver ISO-DEP.
  Future<PassportChipData> readPassport({
    required IsoDepTransceiver transceiver,
    required MrzParseResult cameraMrz,
    NfcProgressCallback? onProgress,
  }) async {
    final stopwatch = Stopwatch()..start();

    // 1. Verifikasi koneksi fisik transceiver & timeout
    onProgress?.call(NfcReadStage.checkingHardware, 'Connecting to passport contactless antenna...');
    if (!transceiver.isConnected) {
      throw const NfcTagLost('Transceiver paspor tidak terhubung');
    }
    await transceiver.setTimeout(5000);

    // Deteksi keberadaan profil PACE (SAC) pada EF.CardAccess (ICAO Doc 9303 Part 11)
    PaceInfo? paceInfo;
    try {
      paceInfo = await ApduService.detectPaceSupport(transceiver);
    } on Object {
      paceInfo = null;
    }
    qaLog(
      'nfc_card_access',
      (paceInfo != null && paceInfo.paceSupported) ? 'pace_supported' : 'bac_only',
      meta: {
        if (paceInfo != null && paceInfo.paceSupported)
          'protocol': paceInfo.preferredMechanism.protocolDescription,
      },
    );

    // 2 & 3. Establish Secure Channel: BAC terlebih dahulu (K-3) dengan fallback otomatis ke PACE-ECDH-GM
    // (atau PACE lebih dulu bila preferPace=true dan EF.CardAccess mendukung ECDH-GM-AES).
    final authSw = Stopwatch()..start();
    final sessionKeys = await _establishSecureChannel(
      transceiver: transceiver,
      cameraMrz: cameraMrz,
      paceInfo: paceInfo,
      onProgress: onProgress,
    );
    authSw.stop();
    qaLog(
      'nfc_secure_channel',
      'ok',
      ms: authSw.elapsedMilliseconds,
      meta: {'protocol': sessionKeys.cipherAlgorithm.isAes ? 'PACE-GM' : 'BAC'},
    );

    // 4. Membaca EF.COM (File ID 011E) secara opsional (informasional; kegagalan baca/parse tidak menghentikan DG1/DG2)
    onProgress?.call(NfcReadStage.readingEfCom, 'Reading elementary file directory (EF.COM)...');
    final efComSw = Stopwatch()..start();
    final parsedEfCom = await _tryReadOptionalEfCom(
      transceiver: transceiver,
      sessionKeys: sessionKeys,
      onProgress: onProgress,
    );
    efComSw.stop();
    qaLog(
      'nfc_ef_com',
      parsedEfCom != null ? 'ok' : 'skipped',
      ms: efComSw.elapsedMilliseconds,
    );

    // 5. Membaca DG1 (File ID 0101) - Data MRZ Chip
    onProgress?.call(NfcReadStage.readingDg1, 'Reading passport data (DG1: MRZ)...');
    final dg1Sw = Stopwatch()..start();
    final dg1Bytes = await ApduService.readFullElementaryFile(
      transceiver,
      ApduService.fileIdDg1,
      sessionKeys,
    );
    final chipMrz = parseDg1Mrz(dg1Bytes);
    dg1Sw.stop();
    qaLog('nfc_dg1', 'ok', ms: dg1Sw.elapsedMilliseconds, meta: {'bytes': dg1Bytes.length});

    // 6. VALIDASI KRITIS (Phase 8.1 #3): Cocokkan DG1 Chip dengan MRZ OCR Kamera!
    checkMrzConsistency(cameraMrz: cameraMrz, chipMrz: chipMrz);
    qaLog('nfc_mrz_consistency', 'ok');

    // 7. Membaca DG2 (File ID 0102) - Foto Wajah Biometrik Chip (tidak diblokir oleh EF.COM)
    onProgress?.call(NfcReadStage.readingDg2, 'Reading passport portrait photo (DG2)...');
    final dg2Sw = Stopwatch()..start();
    final dg2Bytes = await ApduService.readFullElementaryFile(
      transceiver,
      ApduService.fileIdDg2,
      sessionKeys,
      onProgress: (bytesRead, totalBytes) {
        final kbRead = (bytesRead / 1024).toStringAsFixed(1);
        final kbTotal = (totalBytes / 1024).toStringAsFixed(1);
        onProgress?.call(
          NfcReadStage.readingDg2,
          'Reading passport portrait photo (DG2): $kbRead / $kbTotal KB...',
        );
      },
    );
    dg2Sw.stop();
    qaLog('nfc_dg2_read', 'ok', ms: dg2Sw.elapsedMilliseconds, meta: {'bytes': dg2Bytes.length});

    // 8. Parsing & Dekode Foto Wajah DG2 (ISO 19794-5 + JPEG / JPEG 2000)
    onProgress?.call(NfcReadStage.readingDg2, 'Decoding passport portrait photo (DG2)...');
    final decodeSw = Stopwatch()..start();
    final parsedDg2 = Dg2Parser.parse(dg2Bytes);
    final decodedPhoto = await _imageDecoder.decode(parsedDg2);
    decodeSw.stop();
    qaLog(
      'nfc_dg2_decode',
      decodedPhoto.decodeError == null ? 'ok' : 'error',
      ms: decodeSw.elapsedMilliseconds,
      meta: {
        'format': decodedPhoto.sourceFormat,
        'width': decodedPhoto.width,
        'height': decodedPhoto.height,
        'bytes': decodedPhoto.displayableBytes?.length ?? 0,
        if (decodedPhoto.decodeError != null) 'error': decodedPhoto.decodeError,
      },
    );

    // 9. Membaca EF.SOD (File ID 011D) - Security Object for Data
    onProgress?.call(NfcReadStage.readingEfSod, 'Reading signed security data (SOD)...');
    final sodSw = Stopwatch()..start();
    final efSodBytes = await ApduService.readFullElementaryFile(
      transceiver,
      ApduService.fileIdEfSod,
      sessionKeys,
    );
    sodSw.stop();
    qaLog('nfc_ef_sod', 'ok', ms: sodSw.elapsedMilliseconds, meta: {'bytes': efSodBytes.length});

    // 10. Verifikasi Kriptografis Passive Authentication (PA) atas DG1 & DG2
    onProgress?.call(NfcReadStage.readingEfSod, 'Cryptographically verifying SOD against ICAO PKD CSCA...');
    final paSw = Stopwatch()..start();
    final passiveAuthResult = await _passiveAuthService.verifyPassiveAuthenticationAsync(
      rawSod: efSodBytes,
      dataGroups: {1: dg1Bytes, 2: dg2Bytes},
      issuingCountry: chipMrz.nationality.isNotEmpty ? chipMrz.nationality : cameraMrz.nationality,
    );
    paSw.stop();
    qaLog(
      'nfc_passive_auth',
      passiveAuthResult.status.name,
      ms: paSw.elapsedMilliseconds,
      meta: {
        'dg1Match': passiveAuthResult.dgHashesMatched[1] == true,
        'dg2Match': passiveAuthResult.dgHashesMatched[2] == true,
      },
    );

    stopwatch.stop();
    qaLog('nfc_read_passport', 'ok', ms: stopwatch.elapsedMilliseconds);
    onProgress?.call(NfcReadStage.completed, 'Chip read and Passive Authentication completed!');

    final List<int> resolvedDataGroups = parsedEfCom != null
        ? <int>{...parsedEfCom.tagsPresent, 1, 2}.toList()
        : <int>[1, 2];

    return PassportChipData(
      ldsVersion: parsedEfCom?.ldsVersion ?? 'N/A',
      dataGroupsPresent: resolvedDataGroups,
      efComParsed: parsedEfCom != null,
      rawDg1: dg1Bytes,
      rawDg2: dg2Bytes,
      rawEfSod: efSodBytes,
      chipMrz: chipMrz,
      passiveAuth: passiveAuthResult,
      readDurationMs: stopwatch.elapsedMilliseconds,
      rawFaceImageBytes: parsedDg2.rawImageBytes,
      displayableFaceImageBytes: decodedPhoto.displayableBytes,
      faceImageFormat: decodedPhoto.sourceFormat,
      faceWidth: decodedPhoto.width,
      faceHeight: decodedPhoto.height,
      faceDecodeError: decodedPhoto.decodeError,
    );
  }

  Future<BacSessionKeys> _establishSecureChannel({
    required IsoDepTransceiver transceiver,
    required MrzParseResult cameraMrz,
    required PaceInfo? paceInfo,
    NfcProgressCallback? onProgress,
  }) async {
    if (_preferPace &&
        paceInfo != null &&
        paceInfo.paceSupported &&
        paceInfo.preferredMechanism.isSupportedEcdhGmAes) {
      try {
        return await _runPaceChannel(
          transceiver: transceiver,
          cameraMrz: cameraMrz,
          paceInfo: paceInfo,
          onProgress: onProgress,
        );
      } on NfcPaceRequired {
        // Fallback ke BAC jika negosiasi PACE tidak diterima
      }
    }

    try {
      return await _runBacChannel(
        transceiver: transceiver,
        cameraMrz: cameraMrz,
        onProgress: onProgress,
      );
    } on NfcApduException {
      if (paceInfo != null && paceInfo.paceSupported) {
        return await _runPaceChannel(
          transceiver: transceiver,
          cameraMrz: cameraMrz,
          paceInfo: paceInfo,
          onProgress: onProgress,
        );
      }
      rethrow;
    } on NfcBacFailed {
      if (paceInfo != null && paceInfo.paceSupported) {
        return await _runPaceChannel(
          transceiver: transceiver,
          cameraMrz: cameraMrz,
          paceInfo: paceInfo,
          onProgress: onProgress,
        );
      }
      rethrow;
    }
  }

  Future<BacSessionKeys> _runBacChannel({
    required IsoDepTransceiver transceiver,
    required MrzParseResult cameraMrz,
    NfcProgressCallback? onProgress,
  }) async {
    onProgress?.call(
      NfcReadStage.establishingSecureChannel,
      'Selecting ICAO ePassport application...',
    );
    await ApduService.selectPassportApplication(transceiver);

    onProgress?.call(
      NfcReadStage.establishingSecureChannel,
      'Establishing secure channel (BAC)...',
    );
    final rndIcc = await ApduService.getChallenge(transceiver);

    final kseed = BacCrypto.deriveBacSeedFromMrz(
      documentNumber:
          cameraMrz.rawDocumentNumber + cameraMrz.rawDocumentNumberCheckDigit,
      birthDate: cameraMrz.rawBirthDate + cameraMrz.rawBirthDateCheckDigit,
      expiryDate: cameraMrz.rawExpiryDate + cameraMrz.rawExpiryDateCheckDigit,
    );
    final kenc = BacCrypto.deriveBacKey(kseed, 1);
    final kmac = BacCrypto.deriveBacKey(kseed, 2);

    final random = Random.secure();
    final rndIfd = Uint8List(8);
    for (int i = 0; i < 8; i++) {
      rndIfd[i] = random.nextInt(256);
    }
    final kIfd = Uint8List(16);
    for (int i = 0; i < 16; i++) {
      kIfd[i] = random.nextInt(256);
    }

    final authData = BacCrypto.buildExternalAuthenticateData(
      kenc: kenc,
      kmac: kmac,
      rndIcc: rndIcc,
      rndIfd: rndIfd,
      kIfd: kIfd,
    );
    final cardCryptogram =
        await ApduService.externalAuthenticate(transceiver, authData);

    return BacCrypto.verifyExternalAuthenticateResponse(
      kenc: kenc,
      kmac: kmac,
      rndIfd: rndIfd,
      kIfd: kIfd,
      responseBytes: cardCryptogram,
    );
  }

  Future<BacSessionKeys> _runPaceChannel({
    required IsoDepTransceiver transceiver,
    required MrzParseResult cameraMrz,
    required PaceInfo paceInfo,
    NfcProgressCallback? onProgress,
  }) async {
    onProgress?.call(
      NfcReadStage.establishingSecureChannel,
      'Establishing secure channel (${paceInfo.preferredMechanism.protocolDescription})...',
    );
    final keys = await _paceService.establishPaceChannel(
      transceiver: transceiver,
      cameraMrz: cameraMrz,
      paceInfo: paceInfo,
    );
    // Pastikan aplikasi eMRTD ICAO dipilih di dalam kanal AES Secure Messaging PACE
    await ApduService.selectPassportApplication(transceiver, keys);
    return keys;
  }

  /// Memulai sesi scanning NFC fisik dengan polling tag ISO 14443-4 pada HP Android (Phase 8.1).
  Future<void> startPhysicalScanningSession({
    required MrzParseResult cameraMrz,
    required NfcProgressCallback onProgress,
    required void Function(PassportChipData data) onSuccess,
    required void Function(AppFailure failure) onError,
  }) async {
    final availability = await checkHardwareAvailability();
    if (availability == NfcAvailability.disabled) {
      qaLog('nfc_session', 'disabled');
      onError(const NfcHardwareUnavailable('NFC is disabled. Please enable NFC in settings.'));
      return;
    }
    if (availability == NfcAvailability.unsupported) {
      qaLog('nfc_session', 'unsupported');
      onError(const NfcHardwareUnavailable('NFC is not supported on this device.', isSupported: false));
      return;
    }

    qaLog('nfc_session', 'waiting_tag');
    onProgress(NfcReadStage.waitingForPassport, 'Hold passport firmly against phone NFC area');

    try {
      await NfcManager.instance.startSession(
        pollingOptions: {NfcPollingOption.iso14443},
        onDiscovered: (NfcTag tag) async {
          try {
            final transceiver = NfcManagerIsoDepTransceiver.fromTag(tag);
            final result = await readPassport(
              transceiver: transceiver,
              cameraMrz: cameraMrz,
              onProgress: onProgress,
            );
            await NfcManager.instance.stopSession();
            onSuccess(result);
          } on AppFailure catch (e) {
            await NfcManager.instance.stopSession();
            qaLog(
              'nfc_session',
              'error',
              meta: {'failureType': e.runtimeType.toString()},
            );
            onError(e);
          } on Object catch (e) {
            await NfcManager.instance.stopSession();
            QaTelemetry.logError('nfc_session', e);
            onError(NfcApduException('NFC reading failed: $e'));
          }
        },
      );
    } on Object catch (e) {
      QaTelemetry.logError('nfc_session', e);
      onError(NfcHardwareUnavailable('Failed to start NFC session: $e'));
    }
  }

  /// Membatalkan sesi scanning fisik aktif.
  Future<void> cancelScanningSession() async {
    try {
      await NfcManager.instance.stopSession();
    } on Object catch (e) {
      if (e is AppFailure) rethrow;
    }
  }

  /// Mencocokkan data MRZ chip terhadap pemindaian optik kamera (Phase 8.1 #3).
  static void checkMrzConsistency({
    required MrzParseResult cameraMrz,
    required MrzParseResult chipMrz,
  }) {
    final cleanCamDoc = cameraMrz.documentNumber.replaceAll('<', '').trim().toUpperCase();
    final cleanChipDoc = chipMrz.documentNumber.replaceAll('<', '').trim().toUpperCase();

    if (cleanCamDoc != cleanChipDoc) {
      throw NfcDataMismatch(
        'Nomor dokumen pada chip NFC ($cleanChipDoc) tidak cocok dengan kamera ($cleanCamDoc)',
        cameraDocumentNumber: cleanCamDoc,
        chipDocumentNumber: cleanChipDoc,
      );
    }

    final cleanCamDob = cameraMrz.rawBirthDate.isNotEmpty
        ? cameraMrz.rawBirthDate
        : cameraMrz.birthDateFormatted.replaceAll(RegExp(r'[^0-9]'), '');
    final cleanChipDob = chipMrz.rawBirthDate.isNotEmpty
        ? chipMrz.rawBirthDate
        : chipMrz.birthDateFormatted.replaceAll(RegExp(r'[^0-9]'), '');
    if (cleanCamDob.isNotEmpty && cleanChipDob.isNotEmpty && cleanCamDob != cleanChipDob) {
      throw NfcDataMismatch(
        'Tanggal lahir pada chip NFC ($cleanChipDob) tidak cocok dengan kamera ($cleanCamDob)',
        cameraDocumentNumber: cleanCamDoc,
        chipDocumentNumber: cleanChipDoc,
      );
    }

    final cleanCamExp = cameraMrz.rawExpiryDate.isNotEmpty
        ? cameraMrz.rawExpiryDate
        : cameraMrz.expiryDateFormatted.replaceAll(RegExp(r'[^0-9]'), '');
    final cleanChipExp = chipMrz.rawExpiryDate.isNotEmpty
        ? chipMrz.rawExpiryDate
        : chipMrz.expiryDateFormatted.replaceAll(RegExp(r'[^0-9]'), '');
    if (cleanCamExp.isNotEmpty && cleanChipExp.isNotEmpty && cleanCamExp != cleanChipExp) {
      throw NfcDataMismatch(
        'Tanggal kedaluwarsa pada chip NFC ($cleanChipExp) tidak cocok dengan kamera ($cleanCamExp)',
        cameraDocumentNumber: cleanCamDoc,
        chipDocumentNumber: cleanChipDoc,
      );
    }
  }

  /// Membaca dan mem-parsing EF.COM secara opsional.
  /// Error koneksi/autentikasi/SM fatal tetap dilempar ulang, sedangkan error format atau
  /// ketiadaan EF.COM dilewati agar pembacaan DG1, DG2, dan EF.SOD tetap dapat berjalan.
  Future<({String ldsVersion, List<int> tagsPresent})?> _tryReadOptionalEfCom({
    required IsoDepTransceiver transceiver,
    required BacSessionKeys sessionKeys,
    NfcProgressCallback? onProgress,
  }) async {
    try {
      final efComBytes = await ApduService.readFullElementaryFile(
        transceiver,
        ApduService.fileIdEfCom,
        sessionKeys,
      );
      return parseEfCom(efComBytes);
    } on NfcTagLost {
      rethrow;
    } on RequestTimeout {
      rethrow;
    } on NfcBacFailed {
      rethrow;
    } on NfcApduException catch (e) {
      if (_isFatalSecureMessagingError(e)) {
        rethrow;
      }
      onProgress?.call(
        NfcReadStage.readingEfCom,
        'EF.COM unavailable or unreadable; continuing directly to DG1/DG2...',
      );
      return null;
    } on ValidationFailure {
      onProgress?.call(
        NfcReadStage.readingEfCom,
        'EF.COM format skipped; continuing directly to DG1/DG2...',
      );
      return null;
    } on FormatException {
      onProgress?.call(
        NfcReadStage.readingEfCom,
        'EF.COM format skipped; continuing directly to DG1/DG2...',
      );
      return null;
    }
  }

  static bool _isFatalSecureMessagingError(NfcApduException e) {
    if (e.sw1 == 0x69 && (e.sw2 == 0x82 || e.sw2 == 0x87 || e.sw2 == 0x88)) {
      return true;
    }
    return e.message.contains('Verifikasi MAC') ||
        e.message.contains('Padding Method 2');
  }

  /// Mem-parsing raw EF.COM (Tag 60) sesuai ICAO Doc 9303 Part 10:
  /// Tag 5F01 (LDS Version), Tag 5F36 (Unicode Version, opsional), dan Tag 5C (Tag List Data Group).
  static ({String ldsVersion, List<int> tagsPresent}) parseEfCom(Uint8List bytes) {
    if (bytes.isEmpty) {
      throw const ValidationFailure('Byte EF.COM chip paspor kosong');
    }

    final outerTlv = ApduService.parseBerTlv(bytes, 0);
    if (outerTlv == null || outerTlv.tag != 0x60) {
      throw const ValidationFailure('Format EF.COM chip paspor tidak valid (Tag 0x60 tidak ditemukan)');
    }

    String version = '';
    final List<int> tags = [];
    int idx = 0;
    final innerBytes = outerTlv.value;

    while (idx < innerBytes.length) {
      final tlv = ApduService.parseBerTlv(innerBytes, idx);
      if (tlv == null) {
        throw const ValidationFailure('Struktur BER-TLV di dalam EF.COM korup atau terpotong');
      }
      if (tlv.tag == 0x5F01) {
        try {
          version = utf8.decode(tlv.value, allowMalformed: false).trim();
        } on FormatException catch (e) {
          throw ValidationFailure('Encoding versi LDS (Tag 5F01) EF.COM tidak valid: $e');
        }
      } else if (tlv.tag == 0x5F36) {
        // Tag 5F36 adalah Unicode Version Number (opsional, ICAO Doc 9303), bukan daftar Data Group.
        try {
          utf8.decode(tlv.value, allowMalformed: false);
        } on FormatException catch (e) {
          throw ValidationFailure('Encoding versi Unicode (Tag 5F36) EF.COM tidak valid: $e');
        }
      } else if (tlv.tag == 0x5C) {
        for (final rawTagByte in tlv.value) {
          final dgNum = _efComTagToDgNumber(rawTagByte);
          if (dgNum != null && !tags.contains(dgNum)) {
            tags.add(dgNum);
          }
        }
      }
      idx += tlv.totalLength;
    }

    if (version.isEmpty) {
      throw const ValidationFailure('EF.COM chip paspor tidak memuat versi LDS (Tag 5F01)');
    }
    if (tags.isEmpty) {
      throw const ValidationFailure('EF.COM chip paspor tidak memuat daftar Data Group (Tag 5C)');
    }

    return (ldsVersion: version, tagsPresent: tags);
  }

  static int? _efComTagToDgNumber(int tagByte) {
    switch (tagByte) {
      case 0x61:
      case 0x01:
        return 1;
      case 0x75:
      case 0x02:
        return 2;
      case 0x63:
      case 0x03:
        return 3;
      case 0x76:
      case 0x04:
        return 4;
      case 0x65:
      case 0x05:
        return 5;
      case 0x66:
      case 0x06:
        return 6;
      case 0x67:
      case 0x07:
        return 7;
      case 0x68:
      case 0x08:
        return 8;
      case 0x69:
      case 0x09:
        return 9;
      case 0x6A:
      case 0x0A:
        return 10;
      case 0x6B:
      case 0x0B:
        return 11;
      case 0x6C:
      case 0x0C:
        return 12;
      case 0x6D:
      case 0x0D:
        return 13;
      case 0x6E:
      case 0x0E:
        return 14;
      case 0x6F:
      case 0x0F:
        return 15;
      case 0x70:
      case 0x10:
        return 16;
      default:
        return null;
    }
  }

  /// Mem-parsing raw DG1 (Tag 61 -> Tag 5F1F -> 88 byte string MRZ TD3) via BER-TLV murni.
  static MrzParseResult parseDg1Mrz(Uint8List dg1Bytes) {
    if (dg1Bytes.isEmpty) {
      throw const ValidationFailure('Byte DG1 paspor kosong');
    }

    final outerTlv = ApduService.parseBerTlv(dg1Bytes, 0);
    if (outerTlv == null || outerTlv.tag != 0x61) {
      throw const ValidationFailure('Format EF.DG1 chip paspor tidak valid (Tag 0x61 tidak ditemukan)');
    }

    Uint8List? mrzValue;
    int idx = 0;
    final inner = outerTlv.value;
    while (idx < inner.length) {
      final tlv = ApduService.parseBerTlv(inner, idx);
      if (tlv == null) {
        throw const ValidationFailure('Struktur BER-TLV di dalam EF.DG1 korup atau terpotong');
      }
      if (tlv.tag == 0x5F1F) {
        mrzValue = tlv.value;
        break;
      }
      idx += tlv.totalLength;
    }

    if (mrzValue == null) {
      throw const ValidationFailure('Tag 5F1F (MRZ) tidak ditemukan di dalam EF.DG1');
    }
    if (mrzValue.length < 88) {
      throw ValidationFailure(
        'Panjang payload MRZ EF.DG1 tidak memenuhi format TD3 88 karakter (${mrzValue.length} byte)',
      );
    }

    final String mrzText;
    try {
      mrzText = utf8.decode(mrzValue.sublist(0, 88), allowMalformed: false);
    } on FormatException catch (e) {
      throw ValidationFailure('Encoding UTF-8/ASCII payload MRZ EF.DG1 tidak valid: $e');
    }

    final line1 = mrzText.substring(0, 44);
    final line2 = mrzText.substring(44, 88);
    return MrzParser.parse(line1, line2, strict: true);
  }
}
