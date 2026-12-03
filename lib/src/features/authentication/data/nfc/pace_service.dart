// lib/src/features/authentication/data/nfc/pace_service.dart

import 'dart:typed_data';
import 'package:qrypta/src/core/error/app_failure.dart';
import 'package:qrypta/src/core/utils/mrz_parser.dart';
import 'package:qrypta/src/features/authentication/data/nfc/apdu_service.dart';
import 'package:qrypta/src/features/authentication/data/nfc/bac_crypto.dart';
import 'package:qrypta/src/features/authentication/data/nfc/iso_dep_transceiver.dart';
import 'package:qrypta/src/features/authentication/data/nfc/pace_crypto.dart';
import 'package:qrypta/src/features/authentication/domain/models/nfc_passport_models.dart';

/// Layanan autentikasi PACE-ECDH-GM (Supplemental Access Control) sesuai ICAO Doc 9303 Part 11.
///
/// Menegakkan pertukaran `MSE:Set AT` -> `GENERAL AUTHENTICATE` Step 1–4 dan menghasilkan
/// [BacSessionKeys] berbasis AES-128 / AES-192 / AES-256 dengan `SSC` 16-byte.
class PaceService {
  const PaceService();

  /// Menjalankan negosiasi PACE-ECDH-GM penuh dengan kunci password $\pi$ dari MRZ.
  ///
  /// Melempar [NfcPaceRequired] bila mekanisme/parameter PACE chip tidak didukung
  /// atau chip menolak setup PACE, dan melempar [NfcBacFailed] bila verifikasi
  /// mutual authentication token (`T_IFD` / `T_ICC`) gagal (MRZ tidak cocok).
  Future<BacSessionKeys> establishPaceChannel({
    required IsoDepTransceiver transceiver,
    required MrzParseResult cameraMrz,
    required PaceInfo paceInfo,
  }) async {
    final mech = paceInfo.preferredMechanism;
    final rawOid = mech.rawOidBytes;
    final paramId = mech.parameterId;

    if (!mech.isSupportedEcdhGmAes ||
        rawOid == null ||
        rawOid.isEmpty ||
        paramId == null) {
      throw NfcPaceRequired(
        'Chip paspor mewajibkan ${mech.protocolDescription} yang belum didukung penuh '
        '(parameterId=${paramId ?? "null"}).',
        protocol: mech.protocolDescription,
      );
    }

    final cipher = PaceCrypto.cipherForOid(mech.protocolOid);
    final baseDomain = PaceCrypto.domainParametersForId(
      paramId,
      protocolLabel: mech.protocolDescription,
    );

    // 1. Turunkan K_\pi dari MRZ_information (20-byte SHA-1 -> KDF counter 3)
    final secretK = PaceCrypto.deriveMrzPasswordSecret(
      documentNumber:
          cameraMrz.rawDocumentNumber + cameraMrz.rawDocumentNumberCheckDigit,
      birthDate: cameraMrz.rawBirthDate + cameraMrz.rawBirthDateCheckDigit,
      expiryDate: cameraMrz.rawExpiryDate + cameraMrz.rawExpiryDateCheckDigit,
    );
    final kPi = PaceCrypto.deriveAesKey(secretK, 3, cipher);

    // 2. MSE:Set AT (00 22 C1 A4) -> Tag 80 (OID), Tag 83 (01=MRZ), Tag 84 (parameterId)
    await _sendMseSetAt(
      transceiver: transceiver,
      rawOidBytes: rawOid,
      parameterId: paramId,
      protocolLabel: mech.protocolDescription,
    );

    // 3. GENERAL AUTHENTICATE Step 1: Minta & dekripsi nonce s
    final encNonce = await _generalAuthenticateStep(
      transceiver: transceiver,
      chaining: true,
      requestInnerData: Uint8List(0),
      expectedResponseTag: 0x80,
      stepName: 'Step 1 (Encrypted Nonce)',
      protocolLabel: mech.protocolDescription,
    );
    if (encNonce.isEmpty || encNonce.length % 16 != 0) {
      throw NfcPaceRequired(
        'Panjang encrypted nonce Step 1 PACE tidak valid (${encNonce.length} byte)',
        protocol: mech.protocolDescription,
      );
    }
    final nonceS = PaceCrypto.aesCbcDecrypt(kPi, Uint8List(16), encNonce);

    // 4. GENERAL AUTHENTICATE Step 2: Generic Mapping (G_tilde = s*G + H)
    final skMapIfd = PaceCrypto.generateRandomScalar(baseDomain.n);
    final pkMapIfd = baseDomain.G * skMapIfd;
    if (pkMapIfd == null || pkMapIfd.isInfinity) {
      throw const ValidationFailure('Gagal membangkitkan kunci publik mapping PACE');
    }
    final pkMapIfdBytes = PaceCrypto.encodeEcPoint(pkMapIfd, baseDomain);

    final pkMapIccBytes = await _generalAuthenticateStep(
      transceiver: transceiver,
      chaining: true,
      requestInnerData: ApduService.buildTlv(0x81, pkMapIfdBytes),
      expectedResponseTag: 0x82,
      stepName: 'Step 2 (Mapping)',
      protocolLabel: mech.protocolDescription,
    );
    final pkMapIcc = PaceCrypto.decodeEcPoint(pkMapIccBytes, baseDomain);
    if (_constantTimeEquals(pkMapIfdBytes, pkMapIccBytes)) {
      throw const NfcApduException(
        'Deteksi pantulan kunci publik mapping PACE (PK_Map_ICC == PK_Map_IFD)',
      );
    }

    final mappedDomain = PaceCrypto.computeGenericMappingDomain(
      baseParams: baseDomain,
      nonceBytes: nonceS,
      mappingPrivateKey: skMapIfd,
      peerMappingPublicKey: pkMapIcc,
    );

    // 5. GENERAL AUTHENTICATE Step 3: Ephemeral ECDH Key Agreement di atas G_tilde
    final skIfd = PaceCrypto.generateRandomScalar(mappedDomain.n);
    final pkIfd = mappedDomain.G * skIfd;
    if (pkIfd == null || pkIfd.isInfinity) {
      throw const ValidationFailure('Gagal membangkitkan kunci publik ephemeral PACE');
    }
    final pkIfdBytes = PaceCrypto.encodeEcPoint(pkIfd, mappedDomain);

    final pkIccBytes = await _generalAuthenticateStep(
      transceiver: transceiver,
      chaining: true,
      requestInnerData: ApduService.buildTlv(0x83, pkIfdBytes),
      expectedResponseTag: 0x84,
      stepName: 'Step 3 (Key Agreement)',
      protocolLabel: mech.protocolDescription,
    );
    final pkIcc = PaceCrypto.decodeEcPoint(pkIccBytes, mappedDomain);
    if (_constantTimeEquals(pkIfdBytes, pkIccBytes)) {
      throw const NfcApduException(
        'Deteksi pantulan kunci publik ephemeral PACE (PK_ICC == PK_IFD)',
      );
    }

    final sharedSecretK = PaceCrypto.computeEcdhSharedSecretX(
      privateKey: skIfd,
      peerPublicKey: pkIcc,
      params: mappedDomain,
    );
    final ksEnc = PaceCrypto.deriveAesKey(sharedSecretK, 1, cipher);
    final ksMac = PaceCrypto.deriveAesKey(sharedSecretK, 2, cipher);

    // 6. GENERAL AUTHENTICATE Step 4: Mutual Authentication Token (T_IFD & T_ICC)
    final tIfd = PaceCrypto.computeAuthToken(
      ksMac: ksMac,
      rawOidBytes: rawOid,
      uncompressedPublicKeyBytes: pkIccBytes,
    );
    final tIcc = await _generalAuthenticateStep(
      transceiver: transceiver,
      chaining: false,
      requestInnerData: ApduService.buildTlv(0x85, tIfd),
      expectedResponseTag: 0x86,
      stepName: 'Step 4 (Mutual Authentication)',
      protocolLabel: mech.protocolDescription,
      treatAuthRejectionAsBacFailed: true,
    );

    final expectedTIcc = PaceCrypto.computeAuthToken(
      ksMac: ksMac,
      rawOidBytes: rawOid,
      uncompressedPublicKeyBytes: pkIfdBytes,
    );
    if (!_constantTimeEquals(tIcc, expectedTIcc)) {
      throw const NfcBacFailed(
        'Verifikasi token autentikasi PACE chip paspor (T_ICC) gagal',
      );
    }

    return BacSessionKeys(
      ksEnc: ksEnc,
      ksMac: ksMac,
      ssc: Uint8List(16),
      cipherAlgorithm: cipher,
    );
  }

  Future<void> _sendMseSetAt({
    required IsoDepTransceiver transceiver,
    required Uint8List rawOidBytes,
    required int parameterId,
    required String protocolLabel,
  }) async {
    final doOid = ApduService.buildTlv(0x80, rawOidBytes);
    final doPwdRef = ApduService.buildTlv(
      0x83,
      Uint8List.fromList([PaceCrypto.passwordRefMrz]),
    );
    final doParamId = ApduService.buildTlv(
      0x84,
      Uint8List.fromList([parameterId]),
    );
    final body = Uint8List.fromList([...doOid, ...doPwdRef, ...doParamId]);
    final apdu = Uint8List.fromList([
      0x00,
      0x22,
      0xC1,
      0xA4,
      body.length,
      ...body,
    ]);

    final resp = await transceiver.transceive(apdu);
    if (resp.length < 2) {
      throw NfcPaceRequired(
        'Respons MSE:Set AT PACE terlalu pendek',
        protocol: protocolLabel,
      );
    }
    final sw1 = resp[resp.length - 2];
    final sw2 = resp[resp.length - 1];
    if (sw1 != 0x90 || sw2 != 0x00) {
      final swHex = _swHex(sw1, sw2);
      throw NfcPaceRequired(
        'Perintah MSE:Set AT PACE ditolak chip (Status $swHex)',
        protocol: protocolLabel,
      );
    }
  }

  Future<Uint8List> _generalAuthenticateStep({
    required IsoDepTransceiver transceiver,
    required bool chaining,
    required Uint8List requestInnerData,
    required int expectedResponseTag,
    required String stepName,
    required String protocolLabel,
    bool treatAuthRejectionAsBacFailed = false,
  }) async {
    final template7c = ApduService.buildTlv(0x7C, requestInnerData);
    final cla = chaining ? 0x10 : 0x00;
    final apdu = Uint8List.fromList([
      cla,
      0x86,
      0x00,
      0x00,
      template7c.length,
      ...template7c,
      0x00,
    ]);

    final resp = await transceiver.transceive(apdu);
    if (resp.length < 2) {
      throw NfcPaceRequired(
        'Respons PACE $stepName terlalu pendek',
        protocol: protocolLabel,
      );
    }
    final sw1 = resp[resp.length - 2];
    final sw2 = resp[resp.length - 1];
    if (sw1 != 0x90 || sw2 != 0x00) {
      if (treatAuthRejectionAsBacFailed &&
          ((sw1 == 0x63 && sw2 == 0x00) ||
              (sw1 == 0x69 && (sw2 == 0x82 || sw2 == 0x88)))) {
        throw const NfcBacFailed(
          'Autentikasi PACE ditolak oleh chip paspor (data MRZ tidak cocok)',
        );
      }
      final swHex = _swHex(sw1, sw2);
      throw NfcPaceRequired(
        'PACE $stepName gagal (Status $swHex)',
        protocol: protocolLabel,
      );
    }

    final payload = resp.sublist(0, resp.length - 2);
    final outer = ApduService.parseBerTlv(payload, 0);
    if (outer == null || outer.tag != 0x7C) {
      throw NfcPaceRequired(
        'Respons PACE $stepName tidak memiliki template TLV 0x7C',
        protocol: protocolLabel,
      );
    }
    final inner = ApduService.parseBerTlv(outer.value, 0);
    if (inner == null || inner.tag != expectedResponseTag) {
      throw NfcPaceRequired(
        'Respons PACE $stepName tidak memiliki tag 0x${expectedResponseTag.toRadixString(16).toUpperCase()}',
        protocol: protocolLabel,
      );
    }
    return inner.value;
  }

  static String _swHex(int sw1, int sw2) =>
      '${sw1.toRadixString(16).padLeft(2, '0')}${sw2.toRadixString(16).padLeft(2, '0')}'.toUpperCase();

  static bool _constantTimeEquals(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    int diff = 0;
    for (int i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}
