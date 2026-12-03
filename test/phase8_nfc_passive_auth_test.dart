// test/phase8_nfc_passive_auth_test.dart

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' as http_testing;
import 'package:pointycastle/asn1.dart';
import 'package:pointycastle/export.dart';
import 'package:qrypta/src/core/data/models/btid_credential_model.dart';
import 'package:qrypta/src/core/data/models/immigration_data.dart';
import 'package:qrypta/src/core/error/app_failure.dart';
import 'package:qrypta/src/core/services/identity/btid_issuance_service.dart';
import 'package:qrypta/src/core/utils/mrz_parser.dart';
import 'package:qrypta/src/features/authentication/data/nfc/apdu_service.dart';
import 'package:qrypta/src/features/authentication/data/nfc/bac_crypto.dart';
import 'package:qrypta/src/features/authentication/data/nfc/csca_trust_store.dart';
import 'package:qrypta/src/features/authentication/data/nfc/dg2_parser.dart';
import 'package:qrypta/src/features/authentication/data/nfc/iso_dep_transceiver.dart';
import 'package:qrypta/src/features/authentication/data/nfc/nfc_passport_service.dart';
import 'package:qrypta/src/features/authentication/data/nfc/pace_crypto.dart';
import 'package:qrypta/src/features/authentication/data/nfc/pace_service.dart';
import 'package:qrypta/src/features/authentication/data/nfc/passive_auth_service.dart';
import 'package:qrypta/src/features/authentication/data/nfc/passport_image_decoder.dart';
import 'package:qrypta/src/features/authentication/data/nfc/passport_photo_storage_service.dart';
import 'package:qrypta/src/features/authentication/data/nfc/sod_parser.dart';
import 'package:qrypta/src/features/authentication/domain/models/nfc_passport_models.dart';
import 'package:qrypta/src/features/authentication/presentation/providers/btid_provider.dart';
import 'fixtures/nfc_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Phase 8.1: ICAO Doc 9303 BAC Key Derivation & Cryptography (Level L1)', () {
    test('L1: Derives BAC seed from MRZ data matching ICAO Doc 9303 Part 11 Appendix D.1', () {
      // Vector spesimen resmi ICAO 9303 Part 11 App D.1:
      // DocNum = L898902C<3, DOB = 6908061, EXP = 9406236
      final kseed = BacCrypto.deriveBacSeedFromMrz(
        documentNumber: 'L898902C<',
        birthDate: '690806',
        expiryDate: '940623',
      );

      // Kseed persis: 23 9A B9 CB 28 2D AF 66 23 1D C5 A4 DF 6B FB AE
      const expectedKseedHex = '239AB9CB282DAF66231DC5A4DF6BFBAE';
      final actualKseedHex = kseed.map((b) => b.toRadixString(16).padLeft(2, '0')).join('').toUpperCase();

      expect(actualKseedHex, equals(expectedKseedHex));
    });

    test('L1: Derives identical BAC seed from human-formatted date strings (defensive fix)', () {
      final kseedFromFormatted = BacCrypto.deriveBacSeedFromMrz(
        documentNumber: 'L898902C<',
        birthDate: '06 Aug 1969',
        expiryDate: '23 Jun 1994',
      );
      const expectedKseedHex = '239AB9CB282DAF66231DC5A4DF6BFBAE';
      final actualHex = kseedFromFormatted.map((b) => b.toRadixString(16).padLeft(2, '0')).join('').toUpperCase();
      expect(actualHex, equals(expectedKseedHex));
    });

    test('L1: MrzParseResult extracts raw YYMMDD and check digits accurately for BAC', () {
      final mrz = MrzParser.parse(
        NfcTestFixtures.utopiaMrzLine1,
        NfcTestFixtures.utopiaMrzLine2,
      );
      expect(mrz.rawDocumentNumber, equals('L898902C3'));
      expect(mrz.rawDocumentNumberCheckDigit, equals('6'));
      expect(mrz.rawBirthDate, equals('740812'));
      expect(mrz.rawBirthDateCheckDigit, equals('2'));
      expect(mrz.rawExpiryDate, equals('120415'));
      expect(mrz.rawExpiryDateCheckDigit, equals('9'));
    });

    test('L1: Derives Kenc and Kmac with odd-parity adjustment matching ICAO Doc 9303 Appendix D.1', () {
      final kseed = Uint8List.fromList([
        0x23, 0x9A, 0xB9, 0xCB, 0x28, 0x2D, 0xAF, 0x66,
        0x23, 0x1D, 0xC5, 0xA4, 0xDF, 0x6B, 0xFB, 0xAE,
      ]);

      final kenc = BacCrypto.deriveBacKey(kseed, 1);
      final kmac = BacCrypto.deriveBacKey(kseed, 2);

      // Nilai resmi Appendix D.1.2:
      // Kenc = AB 94 FD EC F2 67 4F DF B9 B3 91 F8 5D 7F 76 F2
      // Kmac = 79 62 D9 EC E0 3D 1A CD 4C 76 08 9D CE 13 15 43
      const expectedKencHex = 'AB94FDECF2674FDFB9B391F85D7F76F2';
      const expectedKmacHex = '7962D9ECE03D1ACD4C76089DCE131543';

      final actualKencHex = kenc.map((b) => b.toRadixString(16).padLeft(2, '0')).join('').toUpperCase();
      final actualKmacHex = kmac.map((b) => b.toRadixString(16).padLeft(2, '0')).join('').toUpperCase();

      expect(actualKencHex, equals(expectedKencHex));
      expect(actualKmacHex, equals(expectedKmacHex));
    });

    test('L1: Computes ISO/IEC 9797-1 Retail MAC Algorithm 3 over binary payloads', () {
      final kmac = Uint8List.fromList([
        0x79, 0x62, 0xD9, 0xEC, 0xE0, 0x3D, 0x1A, 0xCD,
        0x4C, 0x76, 0x08, 0x9D, 0xCE, 0x13, 0x15, 0x43,
      ]);
      final payload = Uint8List.fromList([0x01, 0x02, 0x03, 0x04, 0x05]);
      final mac = BacCrypto.retailMac(kmac, payload);

      expect(mac.length, equals(8));

      // Determinisme MAC: payload identik menghasilkan hash MAC identik
      final mac2 = BacCrypto.retailMac(kmac, payload);
      expect(mac, equals(mac2));

      // Modifikasi 1 bit mengubah MAC total (avalanche effect)
      final corruptedPayload = Uint8List.fromList([0x01, 0x02, 0x03, 0x04, 0x06]);
      final corruptedMac = BacCrypto.retailMac(kmac, corruptedPayload);
      expect(mac, isNot(equals(corruptedMac)));
    });

    test('L1: 2-key 3DES CBC encryption and decryption roundtrip preserves binary fidelity', () {
      final kenc = Uint8List.fromList([
        0xAB, 0x94, 0xFD, 0xEC, 0xF2, 0x67, 0x4F, 0xDF,
        0xB9, 0xB3, 0x91, 0xF8, 0x5D, 0x7F, 0x76, 0xF2,
      ]);
      final iv = Uint8List(8);
      final plaintext = Uint8List.fromList(List.generate(32, (i) => (i * 7) & 0xFF));

      final ciphertext = BacCrypto.des3CbcEncrypt(kenc, iv, plaintext);
      expect(ciphertext.length, equals(plaintext.length));
      expect(ciphertext, isNot(equals(plaintext)));

      final decrypted = BacCrypto.des3CbcDecrypt(kenc, iv, ciphertext);
      expect(decrypted, equals(plaintext));
    });

    test('L1: Generates mutual authentication cryptogram (eIFD + mIFD) with 40-byte length', () {
      final kenc = Uint8List(16);
      final kmac = Uint8List(16);
      final rndIcc = Uint8List(8);
      final rndIfd = Uint8List(8);
      final kIfd = Uint8List(16);

      final authData = BacCrypto.buildExternalAuthenticateData(
        kenc: kenc,
        kmac: kmac,
        rndIcc: rndIcc,
        rndIfd: rndIfd,
        kIfd: kIfd,
      );

      // eIFD (32 bytes) + mIFD (8 bytes) = 40 bytes
      expect(authData.length, equals(40));
    });

    test('L1: Increment SSC increments big-endian counter correctly', () {
      final ssc = Uint8List.fromList([0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xFE]);
      BacCrypto.incrementSsc(ssc);
      expect(ssc.last, equals(0xFF));

      BacCrypto.incrementSsc(ssc);
      expect(ssc[6], equals(0x01));
      expect(ssc[7], equals(0x00));
    });

    test('L1: Derives real session keys from kIfd ^ kIcc per ICAO Doc 9303 Part 11 Appendix D.3', () {
      // Spesimen vektor ICAO Appendix D.3
      final kIfd = Uint8List.fromList([
        0x0B, 0x47, 0x90, 0x32, 0x3E, 0xB3, 0x19, 0x1C,
        0xB0, 0x49, 0x70, 0xCB, 0x40, 0x52, 0x79, 0x0B,
      ]);
      final kIcc = Uint8List.fromList([
        0x0B, 0x79, 0x52, 0x40, 0xCB, 0x70, 0x49, 0xB0,
        0x1C, 0x19, 0xB3, 0x3E, 0x32, 0x80, 0x4F, 0x0B,
      ]);
      final rndIfd = Uint8List.fromList([0x78, 0x17, 0x23, 0x86, 0x0C, 0x06, 0xC2, 0x26]);
      final rndIcc = Uint8List.fromList([0x46, 0x08, 0xF9, 0x19, 0x88, 0x70, 0x22, 0x12]);

      final sessionKeys = BacCrypto.computeSessionKeys(
        kIfd: kIfd,
        kIcc: kIcc,
        rndIcc: rndIcc,
        rndIfd: rndIfd,
      );

      // Kseed = K.IFD XOR K.ICC = 00 3E C2 72 F5 C3 50 AC AC 50 C3 F5 72 D2 36 00 (persis Appendix D.3)
      // KSenc dan KSmac diturunkan dari session Kseed
      expect(sessionKeys.ksEnc.length, equals(16));
      expect(sessionKeys.ksMac.length, equals(16));

      // Initial SSC = 88 70 22 12 0C 06 C2 26 (4 byte akhir rndIcc || 4 byte akhir rndIfd)
      final expectedSsc = Uint8List.fromList([0x88, 0x70, 0x22, 0x12, 0x0C, 0x06, 0xC2, 0x26]);
      expect(sessionKeys.ssc, equals(expectedSsc));
    });

    test('L1: Secure Messaging APDU wrapping & response unwrapping matches ICAO Doc 9303 Part 11 Appendix D.4', () {
      // Nilai resmi spesimen ICAO Doc 9303 Part 11 Appendix D.4:
      final ksEnc = Uint8List.fromList([
        0x97, 0x9E, 0xC1, 0x3B, 0x1C, 0xBF, 0xE9, 0xDC,
        0xD0, 0x1A, 0xB0, 0xFE, 0xD3, 0x07, 0xEA, 0xE5,
      ]);
      final ksMac = Uint8List.fromList([
        0xF1, 0xCB, 0x1F, 0x1F, 0xB5, 0xAD, 0xF2, 0x08,
        0x80, 0x6B, 0x89, 0xDC, 0x57, 0x9D, 0xC1, 0xF8,
      ]);
      final ssc = Uint8List.fromList([
        0x88, 0x70, 0x22, 0x12, 0x0C, 0x06, 0xC2, 0x26,
      ]);

      final sessionKeys = BacSessionKeys(ksEnc: ksEnc, ksMac: ksMac, ssc: ssc);

      // 1. SELECT EF.COM (00 A4 02 0C 02 01 1E)
      final plainSelectEfCom = Uint8List.fromList([0x00, 0xA4, 0x02, 0x0C, 0x02, 0x01, 0x1E]);
      final protectedSelect = ApduService.wrapSecureMessaging(plainSelectEfCom, sessionKeys);

      const expectedProtectedSelectHex = '0CA4020C158709016375432908C044F68E08BF8B92D635FF24F800';
      final actualProtectedSelectHex = protectedSelect.map((b) => b.toRadixString(16).padLeft(2, '0')).join('').toUpperCase();
      expect(actualProtectedSelectHex, equals(expectedProtectedSelectHex));

      // Respons chip paspor untuk SELECT EF.COM: 99029000 8E08FA855A5D4C50A8ED 9000
      final chipSelectResp = Uint8List.fromList([
        0x99, 0x02, 0x90, 0x00,
        0x8E, 0x08, 0xFA, 0x85, 0x5A, 0x5D, 0x4C, 0x50, 0xA8, 0xED,
        0x90, 0x00,
      ]);
      final unwrappedSelect = ApduService.unwrapSecureMessaging(chipSelectResp, sessionKeys);
      // SELECT EF.COM mengembalikan status 9000 tanpa payload data
      expect(unwrappedSelect, equals(Uint8List.fromList([0x90, 0x00])));

      // 2. READ BINARY 4 byte pertama (00 B0 00 00 04)
      final plainReadBinary = Uint8List.fromList([0x00, 0xB0, 0x00, 0x00, 0x04]);
      final protectedRead = ApduService.wrapSecureMessaging(plainReadBinary, sessionKeys);

      const expectedProtectedReadHex = '0CB000000D9701048E08ED6705417E96BA5500';
      final actualProtectedReadHex = protectedRead.map((b) => b.toRadixString(16).padLeft(2, '0')).join('').toUpperCase();
      expect(actualProtectedReadHex, equals(expectedProtectedReadHex));

      // Respons chip paspor untuk READ BINARY: DO'87 + DO'99 + DO'8E + 9000
      final chipReadResp = Uint8List.fromList([
        0x87, 0x09, 0x01, 0x9F, 0xF0, 0xEC, 0x34, 0xF9, 0x92, 0x26, 0x51,
        0x99, 0x02, 0x90, 0x00,
        0x8E, 0x08, 0xAD, 0x55, 0xCC, 0x17, 0x14, 0x0B, 0x2D, 0xED,
        0x90, 0x00,
      ]);
      final unwrappedRead = ApduService.unwrapSecureMessaging(chipReadResp, sessionKeys);
      // Data terdekripsi EF.COM: Tag 60, Length 14, Tag 5F01 (60 14 5F 01) + SW 9000
      expect(unwrappedRead, equals(Uint8List.fromList([0x60, 0x14, 0x5F, 0x01, 0x90, 0x00])));
    });
  });

  group('Phase 8.1: APDU Framing & IsoDep Transceiver Operations (Level L1)', () {
    test('L1: Builds SELECT APPLICATION (AID A0000002471001) command and parses SW 9000', () async {
      final transceiver = MemoryIsoDepTransceiver();
      // Script respons 9000 untuk Select Application
      transceiver.registerApduResponse('00A4040C07A0000002471001', Uint8List.fromList([0x90, 0x00]));

      await ApduService.selectPassportApplication(transceiver);
      expect(transceiver.isConnected, isTrue);
    });

    test('L1: Rejects status word 6982 as typed NfcBacFailed', () async {
      final transceiver = MemoryIsoDepTransceiver();
      // Script respons 6982 (Security status not satisfied)
      transceiver.registerApduResponse('00A4040C07A0000002471001', Uint8List.fromList([0x69, 0x82]));

      expect(
        () => ApduService.selectPassportApplication(transceiver),
        throwsA(isA<NfcBacFailed>()),
      );
    });

    test('L1: Rejects unknown status words as typed NfcApduException', () async {
      final transceiver = MemoryIsoDepTransceiver();
      // Script respons 6A82 (File not found)
      transceiver.registerApduResponse('00A4040C07A0000002471001', Uint8List.fromList([0x6A, 0x82]));

      expect(
        () => ApduService.selectPassportApplication(transceiver),
        throwsA(isA<NfcApduException>()),
      );
    });

    test('L1: Reads binary files with automatic chunking and ASN.1 length decoding', () async {
      final transceiver = MemoryIsoDepTransceiver();
      final dg1Data = NfcTestFixtures.createDg1Binary();

      // Script SELECT FILE DG1 (0101) -> 9000
      transceiver.registerApduResponse('00A4020C020101', Uint8List.fromList([0x90, 0x00]));

      // Handler READ BINARY cerdas
      final memoryTransceiver = MemoryIsoDepTransceiver(
        customHandler: (apdu) {
          final hex = apdu.map((b) => b.toRadixString(16).padLeft(2, '0')).join('').toUpperCase();
          if (hex == '00A4020C020101') {
            return Uint8List.fromList([0x90, 0x00]);
          }
          if (apdu[1] == 0xB0) {
            final offset = (apdu[2] << 8) | apdu[3];
            final length = apdu[4];
            final slice = dg1Data.sublist(offset, offset + length > dg1Data.length ? dg1Data.length : offset + length);
            return Uint8List.fromList([...slice, 0x90, 0x00]);
          }
          return Uint8List.fromList([0x90, 0x00]);
        },
      );

      final result = await ApduService.readFullElementaryFile(
        memoryTransceiver,
        ApduService.fileIdDg1,
        null,
      );

      expect(result.length, equals(dg1Data.length));
      expect(result, equals(dg1Data));
    });

    test('L1 Chaos: Simulates tag loss mid-read and converts to typed NfcTagLost', () async {
      final transceiver = MemoryIsoDepTransceiver();
      transceiver.triggerTagLoss();

      expect(
        () => ApduService.selectPassportApplication(transceiver),
        throwsA(isA<NfcTagLost>()),
      );
    });
  });

  group('Phase 8.1: End-to-End NFC Passport Read & MRZ Cross-Validation (Level L1)', () {
    late MrzParseResult utopiaMrz;
    late Uint8List testDg1;
    late Uint8List testEfCom;
    late Uint8List testEfSod;

    setUp(() {
      utopiaMrz = MrzParser.parse(
        NfcTestFixtures.utopiaMrzLine1,
        NfcTestFixtures.utopiaMrzLine2,
      );
      testDg1 = NfcTestFixtures.createDg1Binary();
      testEfCom = NfcTestFixtures.createEfComBinary();
      testEfSod = NfcTestFixtures.createSodBinary(dg1Bytes: testDg1, countryCode: 'UTO');
    });

    MemoryIsoDepTransceiver buildMockPassportCardTransceiver({
      Uint8List? customDg1,
      bool failBac = false,
      bool dropTagOnSod = false,
    }) {
      final activeDg1 = customDg1 ?? testDg1;

      return MemoryIsoDepTransceiver(
        customHandler: (apdu) {
          final hex = apdu.map((b) => b.toRadixString(16).padLeft(2, '0')).join('').toUpperCase();

          // 1. SELECT APPLICATION (AID: A0000002471001)
          if (hex == '00A4040C07A0000002471001') {
            return Uint8List.fromList([0x90, 0x00]);
          }

          // 2. GET CHALLENGE
          if (hex == '0084000008') {
            final dummyRndIcc = Uint8List.fromList([0x46, 0x08, 0xF9, 0x19, 0x88, 0x70, 0x22, 0x12]);
            return Uint8List.fromList([...dummyRndIcc, 0x90, 0x00]);
          }

          // 3. EXTERNAL AUTHENTICATE
          if (apdu[1] == 0x82) {
            if (failBac) {
              return Uint8List.fromList([0x69, 0x82]); // Reject BAC
            }
            // Respons kartu External Authenticate (32 byte eICC + 8 byte mICC + 9000)
            final dummyEIcc = Uint8List(32);
            final dummyMIcc = Uint8List(8);
            // Kloning respons terenkripsi valid
            return Uint8List.fromList([...dummyEIcc, ...dummyMIcc, 0x90, 0x00]);
          }

          // 4. SELECT FILE
          if (apdu[1] == 0xA4) {
            return Uint8List.fromList([0x90, 0x00]);
          }

          // 5. READ BINARY
          if (apdu[1] == 0xB0) {
            if (dropTagOnSod && hex.contains('011D')) {
              throw const NfcTagLost('Tag moved away during SOD read');
            }
            final offset = (apdu[2] << 8) | apdu[3];
            final length = apdu[4];

            // Tentukan file mana yang dibaca
            Uint8List targetFile = testEfCom;
            if (offset == 0 && length == 4) {
              targetFile = activeDg1; // default check
            }
            final slice = targetFile.sublist(
              offset,
              offset + length > targetFile.length ? targetFile.length : offset + length,
            );
            return Uint8List.fromList([...slice, 0x90, 0x00]);
          }

          return Uint8List.fromList([0x90, 0x00]);
        },
      );
    }

    test('L1 Negative: Rejects passport chip when DG1 MRZ does not match camera scan MRZ (NfcDataMismatch)', () {
      final cameraMrz = MrzParser.parse(
        NfcTestFixtures.utopiaMrzLine1,
        NfcTestFixtures.utopiaMrzLine2,
      );

      // Buat DG1 dengan nomor paspor berbeda: L999999C
      final tamperedDg1 = NfcTestFixtures.createDg1Binary(
        line2: 'L999999C36UTO7408122F1204159ZE184226B<<<<<10',
      );
      final chipMrz = MrzParser.parse(
        NfcTestFixtures.utopiaMrzLine1,
        'L999999C36UTO7408122F1204159ZE184226B<<<<<10',
      );

      // Verifikasi bahwa validator melempar NfcDataMismatch
      expect(
        () => NfcPassportService.checkMrzConsistency(cameraMrz: cameraMrz, chipMrz: chipMrz),
        throwsA(isA<NfcDataMismatch>()),
      );
    });

    test('L1 Negative: Rejects when BAC Mutual Authentication fails (NfcBacFailed)', () async {
      final transceiver = buildMockPassportCardTransceiver(failBac: true);
      final service = NfcPassportService();

      expect(
        () => service.readPassport(transceiver: transceiver, cameraMrz: utopiaMrz),
        throwsA(isA<NfcBacFailed>()),
      );
    });

    test('L1: Throws NfcPaceRequired when card enforces PACE and rejects BAC', () async {
      // Mock card dengan EF.CardAccess PACE OID dan BAC gagal
      final paceTransceiver = MemoryIsoDepTransceiver(
        customHandler: (apdu) {
          final hex = apdu.map((b) => b.toRadixString(16).padLeft(2, '0')).join('').toUpperCase();
          // SELECT EF.CardAccess (01 1C)
          if (hex == '00A4020C02011C') {
            return Uint8List.fromList([0x90, 0x00]);
          }
          // READ BINARY EF.CardAccess -> return SecurityInfos with PACE OID 04 00 7F 00 07 02 02 04 02 02
          if (hex == '00B0000080') {
            final cardAccessData = Uint8List.fromList([
              0x31, 0x14, 0x30, 0x12,
              0x06, 0x0A, 0x04, 0x00, 0x7F, 0x00, 0x07, 0x02, 0x02, 0x04, 0x02, 0x02,
              0x02, 0x01, 0x02, 0x02, 0x01, 0x01,
            ]);
            return Uint8List.fromList([...cardAccessData, 0x90, 0x00]);
          }
          // SELECT ICAO AID
          if (hex == '00A4040C07A0000002471001') {
            return Uint8List.fromList([0x90, 0x00]);
          }
          // GET CHALLENGE
          if (hex == '0084000008') {
            return Uint8List.fromList([0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x90, 0x00]);
          }
          // EXTERNAL AUTHENTICATE -> Menolak BAC (status 6982)
          if (apdu[1] == 0x82) {
            return Uint8List.fromList([0x69, 0x82]);
          }
          return Uint8List.fromList([0x90, 0x00]);
        },
      );

      final service = NfcPassportService();
      expect(
        () => service.readPassport(transceiver: paceTransceiver, cameraMrz: utopiaMrz),
        throwsA(isA<NfcPaceRequired>().having((e) => e.protocol, 'protocol', contains('PACE-ECDH-GM-AES-CBC-CMAC-128'))),
      );
    });

    test('L1: Correctly handles multi-byte BER-TLV encoding and decoding in ApduService', () {
      final payload150Bytes = Uint8List.fromList(List.generate(150, (i) => i % 256));
      final tlv = ApduService.buildTlv(0x87, payload150Bytes);

      // Tag 0x87, Length 0x81 0x96 (150)
      expect(tlv[0], equals(0x87));
      expect(tlv[1], equals(0x81));
      expect(tlv[2], equals(150));
      expect(tlv.length, equals(3 + 150));

      final parsed = ApduService.parseTlv(tlv, 0);
      expect(parsed, isNotNull);
      expect(parsed!.tag, equals(0x87));
      expect(parsed.value.length, equals(150));
      expect(parsed.totalLength, equals(153));
    });
  });

  group('Phase 8.2: Passive Authentication (PA) & Trust Store Verification (Level L1)', () {
    late Uint8List dg1Bytes;
    late SodTestSpecimen utopiaSpecimen;
    late CscaTrustStore utopiaTrustStore;
    late PassiveAuthService paService;

    setUp(() {
      dg1Bytes = NfcTestFixtures.createDg1Binary();
      utopiaSpecimen = NfcTestFixtures.createSodSpecimen(dg1Bytes: dg1Bytes, countryCode: 'UTO');
      utopiaTrustStore = CscaTrustStore()..loadFromDerBytes(utopiaSpecimen.cscaDerBytes);
      paService = PassiveAuthService(trustStore: utopiaTrustStore);
    });

    test('L1 Positive: Genuine e-Passport with valid DG1 hash, DSC, and Utopia CSCA returns genuine', () {
      final result = paService.verifyPassiveAuthentication(
        rawSod: utopiaSpecimen.sodBytes,
        dataGroups: {1: dg1Bytes},
        issuingCountry: 'UTO',
      );

      expect(result.isValid, isTrue);
      expect(result.status, equals(PassiveAuthStatus.genuine));
      expect(result.isGenuine, isTrue);
      expect(result.dgHashesMatched[1], isTrue);
      expect(result.cscaCountry, contains('Utopia'));
    });

    test('L1 Negative: Tampered DG1 bytes trigger PassiveAuthStatus.hashMismatch (isValid == false)', () {
      final tamperedDg1 = Uint8List.fromList(dg1Bytes);
      tamperedDg1[20] ^= 0xFF;

      final result = paService.verifyPassiveAuthentication(
        rawSod: utopiaSpecimen.sodBytes,
        dataGroups: {1: tamperedDg1},
        issuingCountry: 'UTO',
      );

      expect(result.isValid, isFalse);
      expect(result.status, equals(PassiveAuthStatus.hashMismatch));
      expect(result.isTampered, isTrue);
      expect(result.dgHashesMatched[1], isFalse);
      expect(result.reasons.any((r) => r.contains('Hash Data Group 1 tidak cocok')), isTrue);
    });

    test('L1 Negative: Corrupted/missing digital signature triggers PassiveAuthStatus.signatureInvalid', () {
      final corruptedSigSpecimen = NfcTestFixtures.createSodSpecimen(
        dg1Bytes: dg1Bytes,
        countryCode: 'UTO',
        corruptSignature: true,
      );

      final result = paService.verifyPassiveAuthentication(
        rawSod: corruptedSigSpecimen.sodBytes,
        dataGroups: {1: dg1Bytes},
        issuingCountry: 'UTO',
      );

      expect(result.isValid, isFalse);
      expect(result.status, equals(PassiveAuthStatus.signatureInvalid));
      expect(result.reasons.any((r) => r.contains('Tanda tangan digital SOD')), isTrue);
    });

    test('L1 Negative: Expired Document Signer Certificate (DSC) triggers PassiveAuthStatus.expiredDsc', () {
      final expiredSpecimen = NfcTestFixtures.createSodSpecimen(
        dg1Bytes: dg1Bytes,
        countryCode: 'UTO',
        expiredDsc: true,
      );

      final result = paService.verifyPassiveAuthentication(
        rawSod: expiredSpecimen.sodBytes,
        dataGroups: {1: dg1Bytes},
        issuingCountry: 'UTO',
      );

      expect(result.isValid, isFalse);
      expect(result.status, equals(PassiveAuthStatus.expiredDsc));
      expect(result.reasons.any((r) => r.contains('telah kedaluwarsa')), isTrue);
    });

    test('L1 Honest Unverified Anchor: Country without CSCA in trust store returns unverifiedNoTrustAnchor', () {
      final unlistedSpecimen = NfcTestFixtures.createSodSpecimen(
        dg1Bytes: dg1Bytes,
        countryCode: 'XYZ',
      );

      final result = paService.verifyPassiveAuthentication(
        rawSod: unlistedSpecimen.sodBytes,
        dataGroups: {1: dg1Bytes},
        issuingCountry: 'XYZ',
      );

      // Data Group & tanda tangan DSC sah secara matematis, namun status trust anchor ditandai jujur
      expect(result.isValid, isTrue);
      expect(result.status, equals(PassiveAuthStatus.unverifiedNoTrustAnchor));
      expect(result.hasTrustAnchor, isFalse);
      expect(result.cscaCountry, isNull);
      expect(result.reasons.any((r) => r.contains('UNVERIFIED_NO_TRUST_ANCHOR')), isTrue);
    });
  });

  group('Phase 8.2 & Fase 3: CSCA Trust Store Drop-In & X.509 Parsing Tests', () {
    test('Trust store starts cleanly without placeholder fake anchors (IDN returns unverified until CSCA dropped)', () async {
      final store = CscaTrustStore();
      await store.ensureLoaded();

      expect(store.hasTrustAnchor('IDN'), isFalse);
      expect(store.hasTrustAnchor('GBR'), isFalse);
      expect(store.hasTrustAnchor('UTO'), isFalse);
      expect(store.totalCertificates, equals(0));
    });

    test('Registers dynamic CSCA certificates into trust store', () {
      final store = CscaTrustStore();
      const newCountry = 'NZL';
      expect(store.hasTrustAnchor(newCountry), isFalse);

      store.registerCscaCertificate(
        CscaCertificate(
          countryCode: newCountry,
          countryName: 'New Zealand',
          authorityName: 'Department of Internal Affairs CSCA',
          thumbprintSha256: '99AABBCCDDEEFF00112233445566778899AABBCCDDEEFF001122334455667788',
          notBefore: DateTime.utc(2020, 1, 1),
          notAfter: DateTime.utc(2035, 1, 1),
        ),
      );

      expect(store.hasTrustAnchor(newCountry), isTrue);
    });
  });

  group('Fase 1 (DG2): APDU Hardening, BER-TLV Parsers & End-to-End DG2 Chip Read (Level L1)', () {
    test('L1: extractAsn1HeaderInfo parses 1-byte, 0x81, 0x82, 0x83 lengths and multi-byte tags', () {
      // Tag 0x60, short length 20
      final shortHdr = Uint8List.fromList([0x60, 0x14, 0x5F, 0x01]);
      final shortInfo = ApduService.extractAsn1HeaderInfo(shortHdr);
      expect(shortInfo.headerLength, equals(2));
      expect(shortInfo.totalLength, equals(22));

      // Tag 0x75, 0x81 length 200
      final len81Hdr = Uint8List.fromList([0x75, 0x81, 0xC8, 0x7F, 0x61]);
      final len81Info = ApduService.extractAsn1HeaderInfo(len81Hdr);
      expect(len81Info.headerLength, equals(3));
      expect(len81Info.totalLength, equals(203));

      // Tag 0x75, 0x82 length 25000 (0x61A8)
      final len82Hdr = Uint8List.fromList([0x75, 0x82, 0x61, 0xA8, 0x7F, 0x61]);
      final len82Info = ApduService.extractAsn1HeaderInfo(len82Hdr);
      expect(len82Info.headerLength, equals(4));
      expect(len82Info.totalLength, equals(25004));

      // Tag 0x75, 0x83 length 70000 (0x011170) -> > 64 KB
      final len83Hdr = Uint8List.fromList([0x75, 0x83, 0x01, 0x11, 0x70, 0x7F, 0x61]);
      final len83Info = ApduService.extractAsn1HeaderInfo(len83Hdr);
      expect(len83Info.headerLength, equals(5));
      expect(len83Info.totalLength, equals(70005));

      // Multi-byte tag 0x7F61 + length 0x82 0x01 0x00
      final multiTagHdr = Uint8List.fromList([0x7F, 0x61, 0x82, 0x01, 0x00, 0x02]);
      final multiTagInfo = ApduService.extractAsn1HeaderInfo(multiTagHdr);
      expect(multiTagInfo.headerLength, equals(5));
      expect(multiTagInfo.totalLength, equals(261));

      // Rejects indefinite length 0x80
      expect(
        () => ApduService.extractAsn1HeaderInfo(Uint8List.fromList([0x75, 0x80, 0x00])),
        throwsA(isA<NfcApduException>()),
      );
    });

    test('L1: readFullElementaryFile handles >12KB DG2, progress callbacks, 6282 EOF on final chunk, 6Cxx, and 6700 backoff', () async {
      final largeDg2 = NfcTestFixtures.createSyntheticDg2Binary(imagePayloadSize: 12500);
      final progressEvents = <(int, int)>[];
      int chunk6700Count = 0;
      bool triggered6C = false;

      final transceiver = MemoryIsoDepTransceiver(
        maxChunkSize: 224,
        customHandler: (apdu) {
          final hex = apdu.map((b) => b.toRadixString(16).padLeft(2, '0')).join('').toUpperCase();
          if (hex == '00A4020C020102') {
            return Uint8List.fromList([0x90, 0x00]);
          }
          if (apdu[1] == 0xB0) {
            final offset = (apdu[2] << 8) | apdu[3];
            final length = apdu[4];

            // Simulasikan 6700 (Wrong length) bila chunkSize > 128 pada percobaan pertama
            if (offset > 8 && length > 128 && chunk6700Count == 0) {
              chunk6700Count++;
              return Uint8List.fromList([0x67, 0x00]);
            }

            // Simulasikan 6C XX pada offset tertentu
            if (offset > 500 && !triggered6C && length > 64) {
              triggered6C = true;
              return Uint8List.fromList([0x6C, 0x40]); // Exact 64 bytes
            }

            final end = offset + length > largeDg2.length ? largeDg2.length : offset + length;
            final slice = largeDg2.sublist(offset, end);
            // Kembalikan 6282 EOF warning pada chunk terakhir
            final isLast = end >= largeDg2.length;
            return Uint8List.fromList([...slice, isLast ? 0x62 : 0x90, isLast ? 0x82 : 0x00]);
          }
          return Uint8List.fromList([0x6D, 0x00]);
        },
      );

      final result = await ApduService.readFullElementaryFile(
        transceiver,
        ApduService.fileIdDg2,
        null,
        onProgress: (read, total) => progressEvents.add((read, total)),
      );

      expect(result, equals(largeDg2));
      expect(chunk6700Count, equals(1));
      expect(triggered6C, isTrue);
      expect(progressEvents, isNotEmpty);
      expect(progressEvents.last, equals((largeDg2.length, largeDg2.length)));
    });

    test('L1: readBinary uses odd-INS 0xB1 + DO54 when offset exceeds 32767 bytes', () async {
      Uint8List? capturedExtendedApdu;
      final transceiver = MemoryIsoDepTransceiver(
        customHandler: (apdu) {
          if (apdu[1] == 0xB1) {
            capturedExtendedApdu = Uint8List.fromList(apdu);
            return Uint8List.fromList([0xAA, 0xBB, 0xCC, 0xDD, 0x90, 0x00]);
          }
          return Uint8List.fromList([0x6D, 0x00]);
        },
      );

      final bytes = await ApduService.readBinary(transceiver, 0x8010, 4, null);
      expect(bytes, equals(Uint8List.fromList([0xAA, 0xBB, 0xCC, 0xDD])));
      expect(capturedExtendedApdu, isNotNull);
      // 00 B1 00 00 04 54 02 80 10 04
      expect(
        capturedExtendedApdu,
        equals(Uint8List.fromList([0x00, 0xB1, 0x00, 0x00, 0x04, 0x54, 0x02, 0x80, 0x10, 0x04])),
      );
    });

    test('L1: parseEfCom parses ICAO Tag 5C (61/75/6E) alongside Tag 5F36 Unicode version and rejects missing Tag 5C', () {
      // Real ICAO EF.COM: 5F01 (LDS Version), 5F36 (Unicode Version), 5C (Data Group Tag List)
      final icaoEfCom = NfcTestFixtures.createEfComBinary(
        version: '0108',
        unicodeVersion: '040000',
        dataGroups: [0x61, 0x75, 0x6E],
      );
      final parsedIcao = NfcPassportService.parseEfCom(icaoEfCom);
      expect(parsedIcao.ldsVersion, equals('0108'));
      expect(parsedIcao.tagsPresent, equals([1, 2, 14]));

      // EF.COM tanpa Tag 5C (hanya 5F01 + 5F36) ditolak oleh parseEfCom secara ketat
      final missing5cEfCom = Uint8List.fromList([
        0x60,
        0x0F,
        0x5F,
        0x01,
        0x04,
        ...utf8.encode('0107'),
        0x5F,
        0x36,
        0x06,
        ...utf8.encode('040000'),
      ]);
      expect(
        () => NfcPassportService.parseEfCom(missing5cEfCom),
        throwsA(isA<ValidationFailure>()),
      );

      // Invalid EF.COM (not Tag 0x60) throws ValidationFailure instead of silent fallback
      expect(
        () => NfcPassportService.parseEfCom(Uint8List.fromList([0x00, 0x01, 0x02])),
        throwsA(isA<ValidationFailure>()),
      );
    });

    test('L1: parseDg1Mrz strictly parses BER-TLV 61 -> 5F1F and rejects malformed DG1', () {
      final validDg1 = NfcTestFixtures.createDg1Binary();
      final parsed = NfcPassportService.parseDg1Mrz(validDg1);
      expect(parsed.passportNumber, equals('L898902C3'));
      expect(parsed.nationality, equals('UTO'));

      // DG1 tanpa Tag 5F1F ditolak
      expect(
        () => NfcPassportService.parseDg1Mrz(Uint8List.fromList([0x61, 0x03, 0x5F, 0x01, 0x00])),
        throwsA(isA<ValidationFailure>()),
      );
    });

    test('L1: NfcPassportService bypasses unparseable, missing (6A82), or DG2-omitting EF.COM and reads DG1, DG2 & EF.SOD', () async {
      final utopiaMrz = MrzParser.parse(
        NfcTestFixtures.utopiaMrzLine1,
        NfcTestFixtures.utopiaMrzLine2,
      );
      final dg1 = NfcTestFixtures.createDg1Binary();
      final dg2 = NfcTestFixtures.createSyntheticDg2Binary(imagePayloadSize: 1024);
      final specimen = NfcTestFixtures.createSodSpecimen(dg1Bytes: dg1, dg2Bytes: dg2, countryCode: 'UTO');
      final trustStore = CscaTrustStore()..loadFromDerBytes(specimen.cscaDerBytes);
      final service = NfcPassportService(trustStore: trustStore);

      // 1. EF.COM valid tetapi tidak mencantumkan DG2 (hanya DG1 & DG14) -> DG2 tetap dibaca
      final efComWithoutDg2 = NfcTestFixtures.createEfComBinary(dataGroups: [0x61, 0x6E]);
      final chipFromIncompleteCom = await service.readPassport(
        transceiver: _buildBacCardTransceiver(
          mrz: utopiaMrz,
          efCom: efComWithoutDg2,
          dg1: dg1,
          dg2: dg2,
          sod: specimen.sodBytes,
        ),
        cameraMrz: utopiaMrz,
      );
      expect(chipFromIncompleteCom.efComParsed, isTrue);
      expect(chipFromIncompleteCom.ldsVersion, equals('0107'));
      expect(chipFromIncompleteCom.dataGroupsPresent, equals([1, 14, 2]));
      expect(chipFromIncompleteCom.rawDg2, equals(dg2));
      expect(chipFromIncompleteCom.passiveAuth.status, equals(PassiveAuthStatus.genuine));

      // 2. EF.COM tanpa Tag 5C (hanya 5F01 + 5F36) -> dibypass dengan jujur, DG1/DG2/SOD tetap sukses
      final efComMissing5c = Uint8List.fromList([
        0x60,
        0x0F,
        0x5F,
        0x01,
        0x04,
        ...utf8.encode('0107'),
        0x5F,
        0x36,
        0x06,
        ...utf8.encode('040000'),
      ]);
      final chipFromBadCom = await service.readPassport(
        transceiver: _buildBacCardTransceiver(
          mrz: utopiaMrz,
          efCom: efComMissing5c,
          dg1: dg1,
          dg2: dg2,
          sod: specimen.sodBytes,
        ),
        cameraMrz: utopiaMrz,
      );
      expect(chipFromBadCom.efComParsed, isFalse);
      expect(chipFromBadCom.ldsVersion, equals('N/A'));
      expect(chipFromBadCom.dataGroupsPresent, equals([1, 2]));
      expect(chipFromBadCom.rawDg2, equals(dg2));
      expect(chipFromBadCom.passiveAuth.status, equals(PassiveAuthStatus.genuine));

      // 3. EF.COM mengembalikan SW 6A82 (File Not Found) -> dibypass, DG1/DG2/SOD tetap sukses
      final chipFromMissingCom = await service.readPassport(
        transceiver: _buildBacCardTransceiver(
          mrz: utopiaMrz,
          efCom: efComMissing5c,
          dg1: dg1,
          dg2: dg2,
          sod: specimen.sodBytes,
          missingEfCom: true,
        ),
        cameraMrz: utopiaMrz,
      );
      expect(chipFromMissingCom.efComParsed, isFalse);
      expect(chipFromMissingCom.ldsVersion, equals('N/A'));
      expect(chipFromMissingCom.rawDg2, equals(dg2));
      expect(chipFromMissingCom.passiveAuth.status, equals(PassiveAuthStatus.genuine));
    });

    test('L1 Negative: NfcPassportService fails honestly when DG2 missing (6A82) or fatal tagLoss/6982 occurs on EF.COM', () async {
      final utopiaMrz = MrzParser.parse(
        NfcTestFixtures.utopiaMrzLine1,
        NfcTestFixtures.utopiaMrzLine2,
      );
      final efCom = NfcTestFixtures.createEfComBinary(dataGroups: [0x61, 0x6E]);
      final dg1 = NfcTestFixtures.createDg1Binary();
      final dg2 = NfcTestFixtures.createSyntheticDg2Binary(imagePayloadSize: 1024);
      final sod = NfcTestFixtures.createSodBinary(dg1Bytes: dg1, dg2Bytes: dg2, countryCode: 'UTO');
      final service = NfcPassportService();

      // 1. DG2 benar-benar absen di chip (SELECT 0102 -> 6A82) -> gagal dengan NfcApduException
      await expectLater(
        service.readPassport(
          transceiver: _buildBacCardTransceiver(
            mrz: utopiaMrz,
            efCom: efCom,
            dg1: dg1,
            dg2: dg2,
            sod: sod,
            missingDg2: true,
          ),
          cameraMrz: utopiaMrz,
        ),
        throwsA(isA<NfcApduException>()),
      );

      // 2. Koneksi tag terputus saat membaca EF.COM -> tetap melempar NfcTagLost (tidak dibypass)
      await expectLater(
        service.readPassport(
          transceiver: _buildBacCardTransceiver(
            mrz: utopiaMrz,
            efCom: efCom,
            dg1: dg1,
            dg2: dg2,
            sod: sod,
            throwTagLostOnEfCom: true,
          ),
          cameraMrz: utopiaMrz,
        ),
        throwsA(isA<NfcTagLost>()),
      );

      // 3. Autentikasi/SM ditolak saat membaca EF.COM (6982) -> tetap melempar NfcBacFailed (tidak dibypass)
      await expectLater(
        service.readPassport(
          transceiver: _buildBacCardTransceiver(
            mrz: utopiaMrz,
            efCom: efCom,
            dg1: dg1,
            dg2: dg2,
            sod: sod,
            rejectAuthOnEfCom: true,
          ),
          cameraMrz: utopiaMrz,
        ),
        throwsA(isA<NfcBacFailed>()),
      );
    });

    test('L1 End-to-End: NfcPassportService reads EF.COM, DG1, 15KB DG2, and EF.SOD over real BAC Secure Messaging', () async {
      final utopiaMrz = MrzParser.parse(
        NfcTestFixtures.utopiaMrzLine1,
        NfcTestFixtures.utopiaMrzLine2,
      );
      final efCom = NfcTestFixtures.createEfComBinary(dataGroups: [0x61, 0x75, 0x6E]);
      final dg1 = NfcTestFixtures.createDg1Binary();
      final dg2 = NfcTestFixtures.createSyntheticDg2Binary(imagePayloadSize: 15000);
      final specimen = NfcTestFixtures.createSodSpecimen(dg1Bytes: dg1, dg2Bytes: dg2, countryCode: 'UTO');
      final sod = specimen.sodBytes;
      final trustStore = CscaTrustStore()..loadFromDerBytes(specimen.cscaDerBytes);

      final kseed = BacCrypto.deriveBacSeedFromMrz(
        documentNumber: utopiaMrz.rawDocumentNumber + utopiaMrz.rawDocumentNumberCheckDigit,
        birthDate: utopiaMrz.rawBirthDate + utopiaMrz.rawBirthDateCheckDigit,
        expiryDate: utopiaMrz.rawExpiryDate + utopiaMrz.rawExpiryDateCheckDigit,
      );
      final kenc = BacCrypto.deriveBacKey(kseed, 1);
      final kmac = BacCrypto.deriveBacKey(kseed, 2);
      final rndIcc = Uint8List.fromList([0x46, 0x08, 0xF9, 0x19, 0x88, 0x70, 0x22, 0x12]);
      final kIcc = Uint8List.fromList(List.generate(16, (i) => (i + 0x21) & 0xFF));
      BacSessionKeys? cardSessionKeys;
      Uint8List activeFile = efCom;

      Uint8List wrapCardSmResponse(Uint8List? plainData, int sw1, int sw2, BacSessionKeys keys) {
        BacCrypto.incrementSsc(keys.ssc);
        Uint8List? do87;
        if (plainData != null && plainData.isNotEmpty) {
          final padLen = 8 - (plainData.length % 8);
          final padded = Uint8List(plainData.length + padLen);
          padded.setAll(0, plainData);
          padded[plainData.length] = 0x80;
          final enc = BacCrypto.des3CbcEncrypt(keys.ksEnc, Uint8List(8), padded);
          do87 = ApduService.buildTlv(0x87, Uint8List.fromList([0x01, ...enc]));
        }
        final do99 = Uint8List.fromList([0x99, 0x02, sw1, sw2]);
        final macInput = BytesBuilder();
        macInput.add(keys.ssc);
        if (do87 != null) macInput.add(do87);
        macInput.add(do99);
        final mac = BacCrypto.retailMac(keys.ksMac, macInput.toBytes());
        final do8E = ApduService.buildTlv(0x8E, mac);
        return Uint8List.fromList([
          if (do87 != null) ...do87,
          ...do99,
          ...do8E,
          0x90,
          0x00,
        ]);
      }

      final transceiver = MemoryIsoDepTransceiver(
        maxChunkSize: 224,
        customHandler: (apdu) {
          final hex = apdu.map((b) => b.toRadixString(16).padLeft(2, '0')).join('').toUpperCase();
          if (hex == '00A4020C02011C') return Uint8List.fromList([0x6A, 0x82]); // No EF.CardAccess
          if (hex == '00A4040C07A0000002471001') return Uint8List.fromList([0x90, 0x00]);
          if (hex == '0084000008') return Uint8List.fromList([...rndIcc, 0x90, 0x00]);
          if (apdu[1] == 0x82) {
            final eIfd = apdu.sublist(5, 37);
            final mIfd = apdu.sublist(37, 45);
            if (!bytesEqual(BacCrypto.retailMac(kmac, eIfd), mIfd)) {
              return Uint8List.fromList([0x69, 0x82]);
            }
            final dec = BacCrypto.des3CbcDecrypt(kenc, Uint8List(8), eIfd);
            final rndIfd = dec.sublist(0, 8);
            final kIfd = dec.sublist(16, 32);
            cardSessionKeys = BacCrypto.computeSessionKeys(
              kIfd: kIfd,
              kIcc: kIcc,
              rndIcc: rndIcc,
              rndIfd: rndIfd,
            );
            final sIcc = Uint8List.fromList([...rndIcc, ...rndIfd, ...kIcc]);
            final eIcc = BacCrypto.des3CbcEncrypt(kenc, Uint8List(8), sIcc);
            final mIcc = BacCrypto.retailMac(kmac, eIcc);
            return Uint8List.fromList([...eIcc, ...mIcc, 0x90, 0x00]);
          }
          // Protected SM APDU
          final keys = cardSessionKeys!;
          BacCrypto.incrementSsc(keys.ssc);
          final body = apdu.sublist(5, apdu.length - 1);
          int idx = 0;
          Uint8List? do87Data;
          int le = 0;
          while (idx < body.length) {
            final tlv = ApduService.parseTlv(body, idx)!;
            if (tlv.tag == 0x87) {
              final dec = BacCrypto.des3CbcDecrypt(keys.ksEnc, Uint8List(8), tlv.value.sublist(1));
              int pad = dec.length - 1;
              while (pad >= 0 && dec[pad] == 0x00) {
                pad--;
              }
              do87Data = dec.sublist(0, pad);
            } else if (tlv.tag == 0x97) {
              le = tlv.value[0];
            }
            idx += tlv.totalLength;
          }

          if (apdu[1] == 0xA4 && do87Data != null) {
            final fidHex = do87Data.map((b) => b.toRadixString(16).padLeft(2, '0')).join('').toUpperCase();
            if (fidHex == '011E') activeFile = efCom;
            if (fidHex == '0101') activeFile = dg1;
            if (fidHex == '0102') activeFile = dg2;
            if (fidHex == '011D') activeFile = sod;
            return wrapCardSmResponse(null, 0x90, 0x00, keys);
          }

          if (apdu[1] == 0xB0) {
            final offset = (apdu[2] << 8) | apdu[3];
            final end = offset + le > activeFile.length ? activeFile.length : offset + le;
            final slice = activeFile.sublist(offset, end);
            final isLast = end >= activeFile.length;
            return wrapCardSmResponse(slice, isLast ? 0x62 : 0x90, isLast ? 0x82 : 0x00, keys);
          }

          return wrapCardSmResponse(null, 0x6D, 0x00, keys);
        },
      );

      final stagesSeen = <NfcReadStage>[];
      final dg2Messages = <String>[];
      final service = NfcPassportService(trustStore: trustStore);
      final chipData = await service.readPassport(
        transceiver: transceiver,
        cameraMrz: utopiaMrz,
        onProgress: (stage, msg) {
          stagesSeen.add(stage);
          if (stage == NfcReadStage.readingDg2) {
            dg2Messages.add(msg);
          }
        },
      );

      expect(stagesSeen, contains(NfcReadStage.readingDg2));
      expect(dg2Messages.any((m) => m.contains('KB')), isTrue);
      expect(chipData.rawDg2, equals(dg2));
      expect(chipData.dg2ByteLength, equals(dg2.length));
      expect(chipData.dataGroupsPresent, equals([1, 2, 14]));
      expect(chipData.passiveAuth.status, equals(PassiveAuthStatus.genuine));
      expect(chipData.passiveAuth.dgHashesMatched[1], isTrue);
      expect(chipData.passiveAuth.dgHashesMatched[2], isTrue);
      expect(chipData.hasDisplayableFacePhoto, isTrue);
      expect(chipData.faceImageFormat, equals(PassportFaceImageFormat.jpeg));
      expect(chipData.faceWidth, equals(16));
      expect(chipData.faceHeight, equals(16));
      expect(chipData.faceDecodeError, isNull);
    });
  });

  group('Fase 2: DG2 Parser & Dual-Format Portrait Image Decoder (Level L1)', () {
    test('L1: Dg2Parser parses ISO 19794-5 JPEG payload under Tag 5F2E with exact metadata', () {
      final rawDg2 = NfcTestFixtures.createSyntheticDg2Binary(
        imagePayloadSize: 2048,
        format: PassportFaceImageFormat.jpeg,
        width: 16,
        height: 16,
      );

      final parsed = Dg2Parser.parse(rawDg2);
      expect(parsed.imageFormat, equals(PassportFaceImageFormat.jpeg));
      expect(parsed.width, equals(16));
      expect(parsed.height, equals(16));
      expect(parsed.imageDataTypeCode, equals(0x00));
      expect(parsed.rawImageBytes.length, equals(2048));
      expect(parsed.rawImageBytes.sublist(0, 3), equals([0xFF, 0xD8, 0xFF]));
    });

    test('L1: Dg2Parser supports constructed Tag 7F2E and non-zero feature points', () {
      final rawDg2 = NfcTestFixtures.createSyntheticDg2Binary(
        imagePayloadSize: 700,
        useTag7f2e: true,
        numFeaturePoints: 3,
        width: 320,
        height: 400,
      );

      final parsed = Dg2Parser.parse(rawDg2);
      expect(parsed.imageFormat, equals(PassportFaceImageFormat.jpeg));
      expect(parsed.width, equals(320));
      expect(parsed.height, equals(400));
      expect(parsed.rawImageBytes.sublist(0, 3), equals([0xFF, 0xD8, 0xFF]));
    });

    test('L1: Dg2Parser detects JPEG 2000 JP2 container and J2K codestream magic bytes', () {
      final dg2Jp2 = NfcTestFixtures.createSyntheticDg2Binary(
        format: PassportFaceImageFormat.jpeg2000Jp2,
      );
      final parsedJp2 = Dg2Parser.parse(dg2Jp2);
      expect(parsedJp2.imageFormat, equals(PassportFaceImageFormat.jpeg2000Jp2));
      expect(parsedJp2.imageFormat.isJpeg2000, isTrue);

      final dg2J2k = NfcTestFixtures.createSyntheticDg2Binary(
        format: PassportFaceImageFormat.jpeg2000Codestream,
      );
      final parsedJ2k = Dg2Parser.parse(dg2J2k);
      expect(parsedJ2k.imageFormat, equals(PassportFaceImageFormat.jpeg2000Codestream));
      expect(parsedJ2k.imageFormat.isJpeg2000, isTrue);
    });

    test('L1: Dg2Parser selects facial template via BHT Tag 0x81=0x02 over non-facial templates', () {
      Uint8List wrapTlv(List<int> tag, Uint8List v) {
        final b = BytesBuilder()..add(tag);
        if (v.length < 0x80) {
          b.addByte(v.length);
        } else if (v.length <= 0xFF) {
          b.addByte(0x81);
          b.addByte(v.length);
        } else {
          b.addByte(0x82);
          b.addByte((v.length >> 8) & 0xFF);
          b.addByte(v.length & 0xFF);
        }
        b.add(v);
        return b.toBytes();
      }

      final nonFacialBdb = Uint8List.fromList([0x46, 0x49, 0x52, 0x00, ...Uint8List(64)]);
      final tlv7f60Other = wrapTlv(
        [0x7F, 0x60],
        Uint8List.fromList([
          0xA1, 0x03, 0x81, 0x01, 0x08, // Biometric type 0x08 (non-facial)
          ...wrapTlv([0x5F, 0x2E], nonFacialBdb),
        ]),
      );

      final validFacialDg2 = NfcTestFixtures.createSyntheticDg2Binary(
        imagePayloadSize: NfcTestFixtures.validSyntheticJpegBytes.length,
      );
      // Ekstrak isi 7F61 dari fixture standar lalu tempel template non-facial sebelum template wajah
      final outer75 = ApduService.parseBerTlv(validFacialDg2, 0)!;
      final group7f61 = ApduService.parseBerTlv(outer75.value, 0)!;
      final tlv02 = ApduService.parseBerTlv(group7f61.value, 0)!;
      final facial7f60 = group7f61.value.sublist(tlv02.totalLength);

      final multiBody = Uint8List.fromList([
        0x02, 0x01, 0x02,
        ...tlv7f60Other,
        ...facial7f60,
      ]);

      final combinedDg2 = wrapTlv([0x75], wrapTlv([0x7F, 0x61], multiBody));
      final parsed = Dg2Parser.parse(combinedDg2);
      expect(parsed.imageFormat, equals(PassportFaceImageFormat.jpeg));
      expect(parsed.rawImageBytes, equals(NfcTestFixtures.validSyntheticJpegBytes));
    });

    test('L1: Dg2Parser rejects invalid DG2 structures with ValidationFailure', () {
      expect(
        () => Dg2Parser.parse(Uint8List(0)),
        throwsA(isA<ValidationFailure>()),
      );
      expect(
        () => Dg2Parser.parse(Uint8List.fromList([0x61, 0x02, 0x01, 0x02])),
        throwsA(isA<ValidationFailure>()),
      );

      // BDB dengan magic korup (bukan FAC\0)
      final badMagicDg2 = NfcTestFixtures.createSyntheticDg2Binary();
      // Ubah kemunculan pertama 'F','A','C',0 menjadi 'B','A','D',0
      for (int i = 0; i < badMagicDg2.length - 4; i++) {
        if (badMagicDg2[i] == 0x46 &&
            badMagicDg2[i + 1] == 0x41 &&
            badMagicDg2[i + 2] == 0x43 &&
            badMagicDg2[i + 3] == 0x00) {
          badMagicDg2[i] = 0x42;
          break;
        }
      }
      expect(
        () => Dg2Parser.parse(badMagicDg2),
        throwsA(isA<ValidationFailure>()),
      );

      // Payload gambar non-JPEG & non-JP2 -> ditolak tanpa toleransi palsu
      expect(
        () => Dg2Parser.parse(
          NfcTestFixtures.createSyntheticDg2Binary(
            customImageBytes: Uint8List.fromList(List.filled(64, 0xAA)),
          ),
        ),
        throwsA(isA<ValidationFailure>()),
      );
    });

    test('L1: PassportImageDecoder validates real JPEG via dart:ui and returns dimensions', () async {
      final parsed = Dg2Parser.parse(NfcTestFixtures.createSyntheticDg2Binary());
      final decoder = PassportImageDecoder();

      final decoded = await decoder.decode(parsed);
      expect(decoded.isReadyToDisplay, isTrue);
      expect(decoded.decodeSupported, isTrue);
      expect(decoded.sourceFormat, equals(PassportFaceImageFormat.jpeg));
      expect(decoded.width, equals(16));
      expect(decoded.height, equals(16));
      expect(decoded.decodeError, isNull);
      expect(decoded.displayableBytes, equals(parsed.rawImageBytes));
    });

    test('L1: PassportImageDecoder rejects corrupt JPEG honestly without fake placeholder', () async {
      final corruptJpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x99, 0x11, 0xFF, 0xD9]);
      final parsed = Dg2Parser.parse(
        NfcTestFixtures.createSyntheticDg2Binary(customImageBytes: corruptJpeg),
      );
      final decoder = PassportImageDecoder();

      final decoded = await decoder.decode(parsed);
      expect(decoded.isReadyToDisplay, isFalse);
      expect(decoded.decodeSupported, isFalse);
      expect(decoded.displayableBytes, isNull);
      expect(decoded.decodeError, isNotNull);
    });

    test('L1: PassportImageDecoder decodes JP2 via platform decoder & validates output PNG with dart:ui', () async {
      final parsedJp2 = Dg2Parser.parse(
        NfcTestFixtures.createSyntheticDg2Binary(
          format: PassportFaceImageFormat.jpeg2000Jp2,
        ),
      );

      final fakeDecoder = _FakeJp2Decoder(NfcTestFixtures.validSyntheticPngBytes);
      final decoder = PassportImageDecoder(jp2Decoder: fakeDecoder);

      final decoded = await decoder.decode(parsedJp2);
      expect(fakeDecoder.callCount, equals(1));
      expect(decoded.isReadyToDisplay, isTrue);
      expect(decoded.decodeSupported, isTrue);
      expect(decoded.sourceFormat, equals(PassportFaceImageFormat.jpeg2000Jp2));
      expect(decoded.width, equals(16));
      expect(decoded.height, equals(16));
      expect(decoded.displayableBytes, equals(NfcTestFixtures.validSyntheticPngBytes));
    });

    test('L1: MethodChannelJpeg2000Decoder sends expected method & bytes, and handles MissingPluginException', () async {
      const channel = MethodChannel(MethodChannelJpeg2000Decoder.channelName);
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      String? capturedMethod;
      Uint8List? capturedBytes;

      messenger.setMockMethodCallHandler(channel, (call) async {
        capturedMethod = call.method;
        capturedBytes = (call.arguments as Map)['bytes'] as Uint8List?;
        return NfcTestFixtures.validSyntheticPngBytes;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      const jp2ChannelDecoder = MethodChannelJpeg2000Decoder();
      final inputJp2 = NfcTestFixtures.createSyntheticJp2Payload();
      final pngResult = await jp2ChannelDecoder.decodeToPng(inputJp2);

      expect(capturedMethod, equals('decodeJpeg2000ToPng'));
      expect(capturedBytes, equals(inputJp2));
      expect(pngResult, equals(NfcTestFixtures.validSyntheticPngBytes));

      // Lepas handler untuk menyimulasikan plugin native tidak tersedia -> harus gagal jujur
      messenger.setMockMethodCallHandler(channel, null);
      final decoder = PassportImageDecoder();
      final parsedJp2 = Dg2Parser.parse(
        NfcTestFixtures.createSyntheticDg2Binary(
          format: PassportFaceImageFormat.jpeg2000Jp2,
        ),
      );
      final failedDecode = await decoder.decode(parsedJp2);
      expect(failedDecode.isReadyToDisplay, isFalse);
      expect(failedDecode.decodeSupported, isFalse);
      expect(failedDecode.displayableBytes, isNull);
      expect(failedDecode.decodeError, isNotNull);
    });

    test('L1: PassportChipData.toJson() never leaks raw or displayable face image bytes (Golden Rule R9)', () {
      final mrz = MrzParser.parse(
        NfcTestFixtures.utopiaMrzLine1,
        NfcTestFixtures.utopiaMrzLine2,
      );
      final chipData = PassportChipData(
        ldsVersion: '0107',
        dataGroupsPresent: const [1, 2, 14],
        rawDg1: NfcTestFixtures.createDg1Binary(),
        rawDg2: NfcTestFixtures.createSyntheticDg2Binary(),
        rawEfSod: Uint8List.fromList([0x77, 0x00]),
        chipMrz: mrz,
        passiveAuth: const PassiveAuthResult(
          isValid: false,
          status: PassiveAuthStatus.unverifiedNoTrustAnchor,
          reasons: ['CSCA IDN belum terpasang'],
          issuingCountry: 'UTO',
          dscSubject: 'CN=UTO-DSC',
          dscIssuer: 'CN=UTO-CSCA',
          dscSerial: '01',
          hashAlgorithm: 'SHA-256',
          signatureAlgorithm: 'SHA256withRSA',
          dgHashesMatched: {1: true, 2: true},
        ),
        readDurationMs: 1200,
        rawFaceImageBytes: NfcTestFixtures.validSyntheticJpegBytes,
        displayableFaceImageBytes: NfcTestFixtures.validSyntheticJpegBytes,
        faceImageFormat: PassportFaceImageFormat.jpeg,
        faceWidth: 16,
        faceHeight: 16,
      );

      final encodedJson = jsonEncode(chipData.toJson());
      final jpegB64Prefix = base64Encode(NfcTestFixtures.validSyntheticJpegBytes).substring(0, 16);
      expect(encodedJson.contains(jpegB64Prefix), isFalse);
      expect(encodedJson.contains('rawFaceImageBytes'), isFalse);
      expect(encodedJson.contains('displayableFaceImageBytes'), isFalse);
      expect(chipData.toJson()['faceImageFormat'], equals('JPEG'));
      expect(chipData.toJson()['hasDisplayableFacePhoto'], isTrue);
      expect(chipData.toJson()['faceWidth'], equals(16));
      expect(chipData.toJson()['faceHeight'], equals(16));
    });

    test('L1 End-to-End: NfcPassportService decodes JP2 DG2 when platform decoder provided, and reports honest error when unavailable', () async {
      final utopiaMrz = MrzParser.parse(
        NfcTestFixtures.utopiaMrzLine1,
        NfcTestFixtures.utopiaMrzLine2,
      );
      final efCom = NfcTestFixtures.createEfComBinary(dataGroups: [0x61, 0x75, 0x6E]);
      final dg1 = NfcTestFixtures.createDg1Binary();
      final dg2Jp2 = NfcTestFixtures.createSyntheticDg2Binary(
        format: PassportFaceImageFormat.jpeg2000Jp2,
        imagePayloadSize: 256,
      );
      final sod = NfcTestFixtures.createSodBinary(dg1Bytes: dg1, dg2Bytes: dg2Jp2, countryCode: 'UTO');

      final fakeJp2Decoder = _FakeJp2Decoder(NfcTestFixtures.validSyntheticPngBytes);
      final serviceWithDecoder = NfcPassportService(
        imageDecoder: PassportImageDecoder(jp2Decoder: fakeJp2Decoder),
      );
      final chipDataOk = await serviceWithDecoder.readPassport(
        transceiver: _buildBacCardTransceiver(mrz: utopiaMrz, efCom: efCom, dg1: dg1, dg2: dg2Jp2, sod: sod),
        cameraMrz: utopiaMrz,
      );
      expect(chipDataOk.faceImageFormat, equals(PassportFaceImageFormat.jpeg2000Jp2));
      expect(chipDataOk.hasDisplayableFacePhoto, isTrue);
      expect(chipDataOk.displayableFaceImageBytes, equals(NfcTestFixtures.validSyntheticPngBytes));
      expect(chipDataOk.faceWidth, equals(16));
      expect(chipDataOk.faceHeight, equals(16));
      expect(chipDataOk.faceDecodeError, isNull);

      final serviceNoPlugin = NfcPassportService();
      final chipDataErr = await serviceNoPlugin.readPassport(
        transceiver: _buildBacCardTransceiver(mrz: utopiaMrz, efCom: efCom, dg1: dg1, dg2: dg2Jp2, sod: sod),
        cameraMrz: utopiaMrz,
      );
      expect(chipDataErr.faceImageFormat, equals(PassportFaceImageFormat.jpeg2000Jp2));
      expect(chipDataErr.rawFaceImageBytes, isNotNull);
      expect(chipDataErr.hasDisplayableFacePhoto, isFalse);
      expect(chipDataErr.displayableFaceImageBytes, isNull);
      expect(chipDataErr.faceDecodeError, isNotNull);
      // Trust store kosong default harus melaporkan UNVERIFIED_NO_TRUST_ANCHOR secara jujur
      expect(chipDataErr.passiveAuth.status, equals(PassiveAuthStatus.unverifiedNoTrustAnchor));
      expect(chipDataErr.passiveAuth.isValid, isTrue);
    });
  });

  group('Fase 3: Real Cryptographic Passive Auth & CSCA Drop-In Trust Store (Level L1)', () {
    test('L1: RSA-2048 PKCS#1 v1.5 real X.509 CSCA -> DSC -> EF.SOD verification passes genuine and detects tampering', () {
      final dg1 = NfcTestFixtures.createDg1Binary();
      final dg2 = NfcTestFixtures.createSyntheticDg2Binary();
      final specimen = NfcTestFixtures.createSodSpecimen(
        dg1Bytes: dg1,
        dg2Bytes: dg2,
        countryCode: 'IDN',
        signatureSpec: SodSignatureSpec.rsa2048Pkcs1Sha256,
      );

      final store = CscaTrustStore()..loadFromDerBytes(specimen.cscaDerBytes);
      final pa = PassiveAuthService(trustStore: store);

      final ok = pa.verifyPassiveAuthentication(
        rawSod: specimen.sodBytes,
        dataGroups: {1: dg1, 2: dg2},
        issuingCountry: 'IDN',
      );
      expect(ok.status, equals(PassiveAuthStatus.genuine), reason: 'PA reasons=${ok.reasons}, sigAlgo=${ok.signatureAlgorithm}');
      expect(ok.isValid, isTrue);
      expect(ok.cscaCountry, equals('Republic of Indonesia'));
      expect(ok.signatureAlgorithm, equals('RSA-SHA256'));

      // Modifikasi 1 byte pada signature -> gagal matematis sebagai signatureInvalid
      final badSpecimen = NfcTestFixtures.createSodSpecimen(
        dg1Bytes: dg1,
        dg2Bytes: dg2,
        countryCode: 'IDN',
        signatureSpec: SodSignatureSpec.rsa2048Pkcs1Sha256,
        corruptSignature: true,
      );
      final bad = pa.verifyPassiveAuthentication(
        rawSod: badSpecimen.sodBytes,
        dataGroups: {1: dg1, 2: dg2},
        issuingCountry: 'IDN',
      );
      expect(bad.status, equals(PassiveAuthStatus.signatureInvalid));
      expect(bad.isValid, isFalse);
    });

    test('L1: RSA-2048 RSASSA-PSS real signature verification passes and rejects corrupt signature', () {
      final dg1 = NfcTestFixtures.createDg1Binary();
      final dg2 = NfcTestFixtures.createSyntheticDg2Binary();
      final specimen = NfcTestFixtures.createSodSpecimen(
        dg1Bytes: dg1,
        dg2Bytes: dg2,
        countryCode: 'SGP',
        signatureSpec: SodSignatureSpec.rsa2048PssSha256,
      );

      final store = CscaTrustStore()..loadFromDerBytes(specimen.cscaDerBytes);
      final pa = PassiveAuthService(trustStore: store);

      final ok = pa.verifyPassiveAuthentication(
        rawSod: specimen.sodBytes,
        dataGroups: {1: dg1, 2: dg2},
        issuingCountry: 'SGP',
      );
      expect(ok.status, equals(PassiveAuthStatus.genuine), reason: 'PA reasons=${ok.reasons}, sigAlgo=${ok.signatureAlgorithm}');
      expect(ok.signatureAlgorithm, equals('RSA-PSS'));

      final badSpecimen = NfcTestFixtures.createSodSpecimen(
        dg1Bytes: dg1,
        dg2Bytes: dg2,
        countryCode: 'SGP',
        signatureSpec: SodSignatureSpec.rsa2048PssSha256,
        corruptSignature: true,
      );
      final bad = pa.verifyPassiveAuthentication(
        rawSod: badSpecimen.sodBytes,
        dataGroups: {1: dg1, 2: dg2},
        issuingCountry: 'SGP',
      );
      expect(bad.status, equals(PassiveAuthStatus.signatureInvalid));
      expect(bad.isValid, isFalse);
    });

    test('L1: ECDSA Brainpool P-256r1 & SHA-224 LDS hash verify genuine cleanly', () {
      final dg1 = NfcTestFixtures.createDg1Binary();
      final dg2 = NfcTestFixtures.createSyntheticDg2Binary();
      final specimen = NfcTestFixtures.createSodSpecimen(
        dg1Bytes: dg1,
        dg2Bytes: dg2,
        countryCode: 'IDN',
        signatureSpec: SodSignatureSpec.ecdsaBrainpoolP256Sha256,
        ldsHashOid: SodParser.oidSha224,
      );

      final store = CscaTrustStore()..loadFromDerBytes(specimen.cscaDerBytes);
      final pa = PassiveAuthService(trustStore: store);

      final res = pa.verifyPassiveAuthentication(
        rawSod: specimen.sodBytes,
        dataGroups: {1: dg1, 2: dg2},
        issuingCountry: 'IDN',
      );
      expect(res.status, equals(PassiveAuthStatus.genuine));
      expect(res.hashAlgorithm, equals('SHA-224'));
      expect(res.signatureAlgorithm, equals('ECDSA-SHA256'));
      expect(res.dgHashesMatched[1], isTrue);
      expect(res.dgHashesMatched[2], isTrue);
    });

    test('L1: SodParser handles X.509 v1 DSC (no [0] version tag) and rejects wrong CSCA key', () {
      final dg1 = NfcTestFixtures.createDg1Binary();
      final dg2 = NfcTestFixtures.createSyntheticDg2Binary();
      final v1Specimen = NfcTestFixtures.createSodSpecimen(
        dg1Bytes: dg1,
        dg2Bytes: dg2,
        countryCode: 'UTO',
        signatureSpec: SodSignatureSpec.ecdsaP256Sha256,
        useX509V1Dsc: true,
      );

      // Cocok dengan CSCA yang benar
      final matchingStore = CscaTrustStore()..loadFromDerBytes(v1Specimen.cscaDerBytes);
      final okRes = PassiveAuthService(trustStore: matchingStore).verifyPassiveAuthentication(
        rawSod: v1Specimen.sodBytes,
        dataGroups: {1: dg1, 2: dg2},
        issuingCountry: 'UTO',
      );
      expect(okRes.status, equals(PassiveAuthStatus.genuine));

      // CSCA lain dengan kode negara sama ('UTO') tapi key berbeda (RSA key vs ECDSA DSC) -> wajib signatureInvalid!
      final wrongKeySpecimen = NfcTestFixtures.createSodSpecimen(
        dg1Bytes: dg1,
        dg2Bytes: dg2,
        countryCode: 'UTO',
        signatureSpec: SodSignatureSpec.rsa2048Pkcs1Sha256,
      );
      final wrongStore = CscaTrustStore()..loadFromDerBytes(wrongKeySpecimen.cscaDerBytes);
      final failRes = PassiveAuthService(trustStore: wrongStore).verifyPassiveAuthentication(
        rawSod: v1Specimen.sodBytes,
        dataGroups: {1: dg1, 2: dg2},
        issuingCountry: 'UTO',
      );
      expect(failRes.status, equals(PassiveAuthStatus.signatureInvalid));
      expect(failRes.isValid, isFalse);
    });

    test('L1: Multi-generation CSCA rotation selects matching active CSCA and rejects expired-only CSCA', () {
      final dg1 = NfcTestFixtures.createDg1Binary();
      final dg2 = NfcTestFixtures.createSyntheticDg2Binary();
      final activeSpecimen = NfcTestFixtures.createSodSpecimen(
        dg1Bytes: dg1,
        dg2Bytes: dg2,
        countryCode: 'IDN',
        signatureSpec: SodSignatureSpec.ecdsaP256Sha256,
        cscaSerial: BigInt.from(2),
      );
      final expiredSameCountry = NfcTestFixtures.createSodSpecimen(
        dg1Bytes: dg1,
        dg2Bytes: dg2,
        countryCode: 'IDN',
        signatureSpec: SodSignatureSpec.rsa2048Pkcs1Sha256,
        expiredCsca: true,
        cscaSerial: BigInt.from(1),
      );

      // Hanya CSCA kedaluwarsa dengan signature DSC yang juga expired -> signatureInvalid
      final expiredChain = NfcTestFixtures.createSodSpecimen(
        dg1Bytes: dg1,
        dg2Bytes: dg2,
        countryCode: 'IDN',
        expiredCsca: true,
        cscaSerial: BigInt.from(99),
      );
      final expiredOnlyStore = CscaTrustStore()..loadFromDerBytes(expiredChain.cscaDerBytes);
      final expiredRes = PassiveAuthService(trustStore: expiredOnlyStore).verifyPassiveAuthentication(
        rawSod: expiredChain.sodBytes,
        dataGroups: {1: dg1, 2: dg2},
        issuingCountry: 'IDN',
      );
      expect(expiredRes.status, equals(PassiveAuthStatus.signatureInvalid));
      expect(expiredRes.isValid, isFalse);

      // Multi-cert: sertifikat generasi lama (expired) + sertifikat aktif di store yang sama -> genuine!
      final multiStore = CscaTrustStore()
        ..loadFromDerBytes(expiredSameCountry.cscaDerBytes)
        ..loadFromDerBytes(activeSpecimen.cscaDerBytes);
      expect(multiStore.getTrustAnchors('IDN').length, equals(2));

      final rotatedRes = PassiveAuthService(trustStore: multiStore).verifyPassiveAuthentication(
        rawSod: activeSpecimen.sodBytes,
        dataGroups: {1: dg1, 2: dg2},
        issuingCountry: 'IDN',
      );
      expect(rotatedRes.status, equals(PassiveAuthStatus.genuine));
      expect(rotatedRes.isValid, isTrue);
    });

    test('L1: CscaTrustStore.loadFromAssetBundle parses .der & multi-cert .pem, normalizes C=ID->IDN, and rejects PRIVATE KEY', () async {
      final dg1 = NfcTestFixtures.createDg1Binary();
      // Sertifikat C=ID (2 huruf ISO) harus otomatis dinormalisasi ke ICAO alpha-3 'IDN'
      final idAlpha2Specimen = NfcTestFixtures.createSodSpecimen(
        dg1Bytes: dg1,
        countryCode: 'ID',
        signatureSpec: SodSignatureSpec.ecdsaP256Sha256,
      );
      final sgpSpecimen = NfcTestFixtures.createSodSpecimen(
        dg1Bytes: dg1,
        countryCode: 'SG',
        signatureSpec: SodSignatureSpec.ecdsaBrainpoolP256Sha256,
      );

      String wrapPem(Uint8List der) {
        final b64 = base64Encode(der);
        return '-----BEGIN CERTIFICATE-----\n$b64\n-----END CERTIFICATE-----\n';
      }

      final pemBundle = '${wrapPem(idAlpha2Specimen.cscaDerBytes)}\n${wrapPem(sgpSpecimen.cscaDerBytes)}';
      final testBundle = _InMemoryCscaAssetBundle(
        binaryAssets: {
          'assets/certs/csca/csca_indonesia.der': idAlpha2Specimen.cscaDerBytes,
          'assets/certs/csca/.gitkeep': Uint8List(0),
        },
        stringAssets: {
          'assets/certs/csca/asean_bundle.pem': pemBundle,
          'assets/certs/csca/README.md': '# Ignore non-cert files',
        },
      );

      final store = CscaTrustStore();
      final count = await store.loadFromAssetBundle(testBundle);

      // 1 DER + 2 cert dari multi-cert PEM (IDN dide-duplikasi berdasarkan thumbprint yang sama!)
      expect(count, equals(3));
      expect(store.hasTrustAnchor('IDN'), isTrue);
      expect(store.hasTrustAnchor('SGP'), isTrue);
      expect(store.getTrustAnchors('IDN').length, equals(1)); // deduplikasi thumbprint identik
      expect(store.getTrustAnchor('IDN')!.rawPublicKey, isNotNull);

      // End-to-end verify paspor IDN terhadap asset CSCA yang di-load dari bundle!
      final idnPassportSod = NfcTestFixtures.createSodSpecimen(
        dg1Bytes: dg1,
        countryCode: 'ID',
        signatureSpec: SodSignatureSpec.ecdsaP256Sha256,
      );
      final res = PassiveAuthService(trustStore: store).verifyPassiveAuthentication(
        rawSod: idnPassportSod.sodBytes,
        dataGroups: {1: dg1},
        issuingCountry: 'IDN',
      );
      expect(res.status, equals(PassiveAuthStatus.genuine));
      expect(res.cscaCountry, equals('Republic of Indonesia'));

      // File PEM yang mengandung PRIVATE KEY harus ditolak keras (Golden Rule R9)
      expect(
        () => store.loadFromPemString(
          '-----BEGIN PRIVATE KEY-----\nAAAA\n-----END PRIVATE KEY-----\n${wrapPem(idAlpha2Specimen.cscaDerBytes)}',
        ),
        throwsA(isA<ValidationFailure>()),
      );
    });
  });

  group('Fase 4: Encrypted Local Photo Vault, Credential Summary & R9 Privacy (Level L1)', () {
    test('L1: PassportPhotoStorageService AES-256-GCM roundtrip, ciphertext opacity, tamper detection & delete', () async {
      final tempDir = Directory.systemTemp.createTempSync('qrypta_vault_test_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final keyStore = _InMemoryPhotoKeyStore();
      final vault = PassportPhotoStorageService(
        keyStore: keyStore,
        baseDirectoryProvider: () async => tempDir,
      );

      expect(await vault.hasPhoto(), isFalse);
      expect(await vault.loadPhoto(), isNull);

      final jpegBytes = NfcTestFixtures.validSyntheticJpegBytes;
      await vault.savePhoto(jpegBytes);

      expect(await vault.hasPhoto(), isTrue);
      expect(
        keyStore.data.containsKey(PassportPhotoStorageService.aesKeyStorageKey),
        isTrue,
      );

      // Verifikasi file di disk terenkripsi & tidak mengandung header JPEG/PNG polos
      final vaultFile = File(
        '${tempDir.path}/${PassportPhotoStorageService.vaultSubdir}/${PassportPhotoStorageService.vaultFileName}',
      );
      expect(vaultFile.existsSync(), isTrue);
      final diskBytes = vaultFile.readAsBytesSync();
      expect(_containsSubsequence(diskBytes, [0xFF, 0xD8, 0xFF]), isFalse);
      expect(_containsSubsequence(diskBytes, [0x89, 0x50, 0x4E, 0x47]), isFalse);

      // Dekripsi roundtrip menghasilkan byte identik
      final loaded = await vault.loadPhoto();
      expect(loaded, isNotNull);
      expect(loaded, equals(jpegBytes));

      // Modifikasi 1 byte ciphertext -> AES-GCM tag wajib menolak (R1 anti-fake pass)
      final tampered = Uint8List.fromList(diskBytes);
      tampered[tampered.length - 1] ^= 0xFF;
      vaultFile.writeAsBytesSync(tampered, flush: true);
      await expectLater(
        vault.loadPhoto(),
        throwsA(isA<ValidationFailure>()),
      );

      // deletePhoto membersihkan file vault & kunci
      await vault.deletePhoto();
      expect(await vault.hasPhoto(), isFalse);
      expect(vaultFile.existsSync(), isFalse);
      expect(await vault.loadPhoto(), isNull);
    });

    test('L1: PassportPhotoStorageService rejects empty photo bytes', () async {
      final tempDir = Directory.systemTemp.createTempSync('qrypta_vault_empty_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final vault = PassportPhotoStorageService(
        keyStore: _InMemoryPhotoKeyStore(),
        baseDirectoryProvider: () async => tempDir,
      );

      await expectLater(
        vault.savePhoto(Uint8List(0)),
        throwsA(isA<ValidationFailure>()),
      );
    });

    test('L1: BtidCredentialNotifier.clearCredential deletes encrypted local photo', () async {
      final tempDir = Directory.systemTemp.createTempSync('qrypta_notifier_clear_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final vault = PassportPhotoStorageService(
        keyStore: _InMemoryPhotoKeyStore(),
        baseDirectoryProvider: () async => tempDir,
      );
      await vault.savePhoto(NfcTestFixtures.validSyntheticJpegBytes);
      expect(await vault.hasPhoto(), isTrue);

      final notifier = BtidCredentialNotifier(photoStorage: vault);
      await notifier.clearCredential();

      expect(notifier.state, isNull);
      expect(await vault.hasPhoto(), isFalse);
      expect(await vault.loadPhoto(), isNull);
    });

    test('L1: BtidCredentialModel serializes and deserializes PassportAuthSummary cleanly', () {
      final cred = BtidCredentialModel(
        btidNumber: 'BTID-2026-1020-3040',
        fullName: 'BUDI SANTOSO',
        nationality: 'IDN',
        passportMasked: 'X12••••89',
        dob: '1991-03-14',
        docExpiry: '2031-03-14',
        visaType: 'Visit Visa',
        arrivalDate: '2026-12-01',
        stayExpiry: '2026-12-31',
        levyStatus: 'unpaid',
        walletAddress: '0x1111111111111111111111111111111111111111',
        issuedAt: DateTime.utc(2026, 12, 1),
        passportAuthSummary: const PassportAuthSummary(
          issuingCountry: 'IDN',
          paStatus: 'unverifiedNoTrustAnchor',
          dscSerial: '1A2B3C',
          dg1Matched: true,
          dg2Matched: true,
        ),
      );

      final json = cred.toJson();
      final decoded = BtidCredentialModel.fromJson(json);

      expect(decoded.passportAuthSummary, isNotNull);
      expect(decoded.passportAuthSummary!.issuingCountry, equals('IDN'));
      expect(
        decoded.passportAuthSummary!.paStatus,
        equals('unverifiedNoTrustAnchor'),
      );
      expect(decoded.passportAuthSummary!.dscSerial, equals('1A2B3C'));
      expect(decoded.passportAuthSummary!.dg1Matched, isTrue);
      expect(decoded.passportAuthSummary!.dg2Matched, isTrue);
      expect(
        decoded.passportAuthSummary!.displayAuthorityLabel,
        equals('IDN · UNVERIFIED_NO_TRUST_ANCHOR (DSC Valid)'),
      );
    });

    test('L1 Privacy (R9): BtidIssuanceService payload never contains DG2 photo bytes or raw MRZ', () async {
      late String capturedBody;
      final mockClient = http_testing.MockClient((req) async {
        if (req.url.path.endsWith('/credentials/btid')) {
          capturedBody = req.body;
          return http.Response(
            jsonEncode({
              'status': 'success',
              'data': {
                'btidNumber': 'BTID-2026-5566-7788',
                'issuedAt': '2026-12-03T08:00:00Z',
                'expiresAt': '2027-01-02',
              },
            }),
            201,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('{"error":"not found"}', 404);
      });

      final mrz = MrzParser.parse(
        'P<GBRWAYFARER<<ALEXANDER<<<<<<<<<<<<<<<<<<<<',
        '7481920310GBR9206155M3206155XYZ987<<<<<<<<06',
      );
      final service = BtidIssuanceService(
        httpClient: mockClient,
        baseUrl: 'https://staging.example.test/api/v1',
      );
      await service.issueCredential(
        mrzResult: mrz,
        walletAddress: '0x2222222222222222222222222222222222222222',
        immigrationData: const ImmigrationData(
          visaType: 'Visit Visa',
          stayExpiry: '2027-01-02',
          source: 'immigration_authority',
        ),
      );

      final jpegB64 = base64Encode(NfcTestFixtures.validSyntheticJpegBytes);
      expect(capturedBody.contains('rawDg2'), isFalse);
      expect(capturedBody.contains('faceImageBytes'), isFalse);
      expect(capturedBody.contains('displayableFaceImageBytes'), isFalse);
      expect(capturedBody.contains(jpegB64), isFalse);
      expect(capturedBody.contains(mrz.rawLine1), isFalse);
      expect(capturedBody.contains(mrz.rawLine2), isFalse);
      expect(capturedBody.contains(mrz.documentNumber), isFalse);
    });
  });

  group('Fase 5: PACE-ECDH-GM-AES-CBC-CMAC-128/256 & AES Secure Messaging (Level L1)', () {
    test('L1: PaceCrypto.aesCmac matches official RFC 4493 AES-128-CMAC test vectors', () {
      final key = _hexBytes('2b7e151628aed2a6abf7158809cf4f3c');

      // RFC 4493 Example 1: 0 bytes
      final mac0 = PaceCrypto.aesCmac(key, Uint8List(0), tagLength: 16);
      expect(_bytesHex(mac0), equals('BB1D6929E95937287FA37D129B756746'));

      // RFC 4493 Example 2: 16 bytes
      final msg16 = _hexBytes('6bc1bee22e409f96e93d7e117393172a');
      final mac16 = PaceCrypto.aesCmac(key, msg16, tagLength: 16);
      expect(_bytesHex(mac16), equals('070A16B46B4D4144F79BDD9DD04A287C'));

      // RFC 4493 Example 3: 40 bytes (truncated 8 bytes used in ICAO SM)
      final msg40 = _hexBytes(
        '6bc1bee22e409f96e93d7e117393172aae2d8a571e03ac9c9eb76fac45af8e5130c81c46a35ce411',
      );
      final mac40Full = PaceCrypto.aesCmac(key, msg40, tagLength: 16);
      final mac40Trunc = PaceCrypto.aesCmac(key, msg40, tagLength: 8);
      expect(_bytesHex(mac40Full), equals('DFA66747DE9AE63030CA32611497C827'));
      expect(_bytesHex(mac40Trunc), equals('DFA66747DE9AE630'));
    });

    test('L1: PaceInfo.parseFromBytes parses SecurityInfos SET OF SEQUENCE and prioritizes ECDH-GM-AES-256', () {
      final cardAccessBytes = _buildCardAccessSecurityInfos([
        (
          oid: PaceCrypto.oidPaceEcdhGmAes128,
          version: 2,
          parameterId: 12,
        ),
        (
          oid: PaceCrypto.oidPaceEcdhGmAes256,
          version: 2,
          parameterId: 13,
        ),
      ]);

      final info = PaceInfo.parseFromBytes(cardAccessBytes);
      expect(info, isNotNull);
      expect(info!.paceSupported, isTrue);
      expect(info.allMechanisms.length, equals(2));
      expect(info.protocolOid, equals(PaceCrypto.oidPaceEcdhGmAes256));
      expect(info.protocolDescription, equals('PACE-ECDH-GM-AES-CBC-CMAC-256'));
      expect(info.parameterId, equals(13));
    });

    test('L1: ApduService AES-128 & AES-256 Secure Messaging roundtrip and MAC tamper detection', () {
      for (final cipher in [SmCipherAlgorithm.aes128, SmCipherAlgorithm.aes256]) {
        final keyLen = PaceCrypto.aesKeyByteLength(cipher);
        final ksEnc = Uint8List.fromList(List.generate(keyLen, (i) => (i * 7 + 3) & 0xFF));
        final ksMac = Uint8List.fromList(List.generate(keyLen, (i) => (i * 11 + 5) & 0xFF));
        final ifdKeys = BacSessionKeys(
          ksEnc: ksEnc,
          ksMac: ksMac,
          ssc: Uint8List(16),
          cipherAlgorithm: cipher,
        );
        final iccKeys = BacSessionKeys(
          ksEnc: ksEnc,
          ksMac: ksMac,
          ssc: Uint8List(16),
          cipherAlgorithm: cipher,
        );

        // SELECT FILE (01 02) plaintext -> wrap AES SM -> unwrap card side
        final plainCmd = Uint8List.fromList([0x00, 0xA4, 0x02, 0x0C, 0x02, 0x01, 0x02]);
        final wrappedCmd = ApduService.wrapSecureMessaging(plainCmd, ifdKeys);
        expect(wrappedCmd[0], equals(0x0C));
        expect(ifdKeys.ssc[15], equals(1));

        // Simulasi respon kartu (18 byte payload plaintext) dienkripsi dengan AES SM
        BacCrypto.incrementSsc(iccKeys.ssc); // command step
        BacCrypto.incrementSsc(iccKeys.ssc); // response step
        final plainRespData = Uint8List.fromList(List.generate(18, (i) => i + 0x40));
        final padLen = 16 - (plainRespData.length % 16);
        final paddedResp = Uint8List(plainRespData.length + padLen)
          ..setAll(0, plainRespData)
          ..[plainRespData.length] = 0x80;
        final respIv = PaceCrypto.aesEcbEncryptBlock(iccKeys.ksEnc, iccKeys.ssc);
        final encResp = PaceCrypto.aesCbcEncrypt(iccKeys.ksEnc, respIv, paddedResp);
        final do87 = ApduService.buildTlv(0x87, Uint8List.fromList([0x01, ...encResp]));
        final do99 = Uint8List.fromList([0x99, 0x02, 0x90, 0x00]);
        final macInput = Uint8List.fromList([...iccKeys.ssc, ...do87, ...do99]);
        final mac = PaceCrypto.aesCmac(iccKeys.ksMac, macInput, tagLength: 8);
        final do8E = ApduService.buildTlv(0x8E, mac);
        final protectedResp = Uint8List.fromList([...do87, ...do99, ...do8E, 0x90, 0x00]);

        final unwrapped = ApduService.unwrapSecureMessaging(protectedResp, ifdKeys);
        expect(unwrapped.sublist(0, unwrapped.length - 2), equals(plainRespData));
        expect(unwrapped[unwrapped.length - 2], equals(0x90));
        expect(unwrapped[unwrapped.length - 1], equals(0x00));

        // Modifikasi 1 byte pada DO'8E MAC harus melempar NfcApduException
        final tamperedResp = Uint8List.fromList(protectedResp);
        tamperedResp[tamperedResp.length - 3] ^= 0x01;
        final badIfdKeys = BacSessionKeys(
          ksEnc: ksEnc,
          ksMac: ksMac,
          ssc: Uint8List.fromList(iccKeys.ssc)..[15] = iccKeys.ssc[15] - 1,
          cipherAlgorithm: cipher,
        );
        expect(
          () => ApduService.unwrapSecureMessaging(tamperedResp, badIfdKeys),
          throwsA(isA<NfcApduException>()),
        );
      }
    });

    test('L1 End-to-End: NfcPassportService upgrades seamlessly from rejected BAC (6982) to PACE-ECDH-GM-AES-128 & AES-256 and reads DG2 + PA', () async {
      final utopiaMrz = MrzParser.parse(
        NfcTestFixtures.utopiaMrzLine1,
        NfcTestFixtures.utopiaMrzLine2,
      );
      final efCom = NfcTestFixtures.createEfComBinary(dataGroups: [0x61, 0x75, 0x6E]);
      final dg1 = NfcTestFixtures.createDg1Binary();
      final dg2 = NfcTestFixtures.createSyntheticDg2Binary(imagePayloadSize: 14000);
      final specimen = NfcTestFixtures.createSodSpecimen(
        dg1Bytes: dg1,
        dg2Bytes: dg2,
        countryCode: 'UTO',
      );
      final trustStore = CscaTrustStore()..loadFromDerBytes(specimen.cscaDerBytes);

      for (final testCase in [
        (oid: PaceCrypto.oidPaceEcdhGmAes128, paramId: 12), // secp256r1 + AES-128
        (oid: PaceCrypto.oidPaceEcdhGmAes256, paramId: 13), // brainpoolP256r1 + AES-256
      ]) {
        final transceiver = _buildPaceOnlyCardTransceiver(
          cardMrz: utopiaMrz,
          oid: testCase.oid,
          parameterId: testCase.paramId,
          efCom: efCom,
          dg1: dg1,
          dg2: dg2,
          sod: specimen.sodBytes,
        );

        final stages = <String>[];
        final service = NfcPassportService(trustStore: trustStore);
        final chipData = await service.readPassport(
          transceiver: transceiver,
          cameraMrz: utopiaMrz,
          onProgress: (stage, msg) => stages.add('${stage.name}:$msg'),
        );

        expect(stages.any((s) => s.contains('PACE-ECDH-GM-AES-CBC-CMAC')), isTrue);
        expect(chipData.rawDg2, equals(dg2));
        expect(chipData.hasDisplayableFacePhoto, isTrue);
        expect(chipData.passiveAuth.status, equals(PassiveAuthStatus.genuine));
        expect(chipData.passiveAuth.dgHashesMatched[1], isTrue);
        expect(chipData.passiveAuth.dgHashesMatched[2], isTrue);
      }
    });

    test('L1 Negative: PACE-GM rejects wrong MRZ password and rogue card T_ICC with NfcBacFailed', () async {
      final cardMrz = MrzParser.parse(
        NfcTestFixtures.utopiaMrzLine1,
        NfcTestFixtures.utopiaMrzLine2,
      );
      final wrongMrz = MrzParser.parse(
        NfcTestFixtures.utopiaMrzLine1,
        'L898902C36UTO7408132F1204159ZE184226B<<<<<10', // 1 digit DOB diubah
      );
      final efCom = NfcTestFixtures.createEfComBinary(dataGroups: [0x61, 0x75]);
      final dg1 = NfcTestFixtures.createDg1Binary();
      final dg2 = NfcTestFixtures.createSyntheticDg2Binary(imagePayloadSize: 1024);
      final specimen = NfcTestFixtures.createSodSpecimen(dg1Bytes: dg1, dg2Bytes: dg2, countryCode: 'UTO');

      // 1. Salah MRZ -> chip menolak token T_IFD pada Step 4 (63 00) -> NfcBacFailed
      final wrongMrzTransceiver = _buildPaceOnlyCardTransceiver(
        cardMrz: cardMrz,
        oid: PaceCrypto.oidPaceEcdhGmAes128,
        parameterId: 12,
        efCom: efCom,
        dg1: dg1,
        dg2: dg2,
        sod: specimen.sodBytes,
      );
      await expectLater(
        NfcPassportService().readPassport(
          transceiver: wrongMrzTransceiver,
          cameraMrz: wrongMrz,
        ),
        throwsA(isA<NfcBacFailed>()),
      );

      // 2. Kartu palsu mengirim T_ICC rusak -> terminal menolak -> NfcBacFailed
      final rogueCardTransceiver = _buildPaceOnlyCardTransceiver(
        cardMrz: cardMrz,
        oid: PaceCrypto.oidPaceEcdhGmAes256,
        parameterId: 13,
        efCom: efCom,
        dg1: dg1,
        dg2: dg2,
        sod: specimen.sodBytes,
        corruptCardToken: true,
      );
      await expectLater(
        NfcPassportService().readPassport(
          transceiver: rogueCardTransceiver,
          cameraMrz: cardMrz,
        ),
        throwsA(isA<NfcBacFailed>()),
      );
    });
  });
}

Uint8List _hexBytes(String hex) {
  final clean = hex.replaceAll(RegExp(r'\s+'), '');
  final out = Uint8List(clean.length ~/ 2);
  for (int i = 0; i < out.length; i++) {
    out[i] = int.parse(clean.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

String _bytesHex(Uint8List bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join('').toUpperCase();

Uint8List _buildCardAccessSecurityInfos(
  List<({String oid, int version, int parameterId})> entries,
) {
  final set = ASN1Set();
  for (final e in entries) {
    final seq = ASN1Sequence()
      ..add(ASN1ObjectIdentifier.fromIdentifierString(e.oid))
      ..add(ASN1Integer(BigInt.from(e.version)))
      ..add(ASN1Integer(BigInt.from(e.parameterId)));
    set.add(seq);
  }
  return set.encode();
}

MemoryIsoDepTransceiver _buildPaceOnlyCardTransceiver({
  required MrzParseResult cardMrz,
  required String oid,
  required int parameterId,
  required Uint8List efCom,
  required Uint8List dg1,
  required Uint8List dg2,
  required Uint8List sod,
  bool corruptCardToken = false,
}) {
  final cardAccess = _buildCardAccessSecurityInfos([
    (oid: oid, version: 2, parameterId: parameterId),
  ]);
  final cipher = PaceCrypto.cipherForOid(oid);
  final baseDomain = PaceCrypto.domainParametersForId(parameterId);
  final secretK = PaceCrypto.deriveMrzPasswordSecret(
    documentNumber: cardMrz.rawDocumentNumber + cardMrz.rawDocumentNumberCheckDigit,
    birthDate: cardMrz.rawBirthDate + cardMrz.rawBirthDateCheckDigit,
    expiryDate: cardMrz.rawExpiryDate + cardMrz.rawExpiryDateCheckDigit,
  );
  final kPi = PaceCrypto.deriveAesKey(secretK, 3, cipher);

  Uint8List? rawOidBytes;
  Uint8List? cardNonce;
  BigInt? cardSkMap;
  ECDomainParameters? mappedDomain;
  BigInt? cardSkEph;
  Uint8List? cardPkEphBytes;
  Uint8List? terminalPkEphBytes;
  BacSessionKeys? cardSmKeys;
  Uint8List activeFile = efCom;
  bool aidSelectedUnderSm = false;

  Uint8List wrapAesSmResp(Uint8List? plainData, int sw1, int sw2, BacSessionKeys keys) {
    BacCrypto.incrementSsc(keys.ssc);
    Uint8List? do87;
    if (plainData != null && plainData.isNotEmpty) {
      final padLen = 16 - (plainData.length % 16);
      final padded = Uint8List(plainData.length + padLen)
        ..setAll(0, plainData)
        ..[plainData.length] = 0x80;
      final iv = PaceCrypto.aesEcbEncryptBlock(keys.ksEnc, keys.ssc);
      final enc = PaceCrypto.aesCbcEncrypt(keys.ksEnc, iv, padded);
      do87 = ApduService.buildTlv(0x87, Uint8List.fromList([0x01, ...enc]));
    }
    final do99 = Uint8List.fromList([0x99, 0x02, sw1, sw2]);
    final macInput = Uint8List.fromList([
      ...keys.ssc,
      if (do87 != null) ...do87,
      ...do99,
    ]);
    final do8E = ApduService.buildTlv(0x8E, PaceCrypto.aesCmac(keys.ksMac, macInput, tagLength: 8));
    return Uint8List.fromList([
      if (do87 != null) ...do87,
      ...do99,
      ...do8E,
      sw1,
      sw2,
    ]);
  }

  return MemoryIsoDepTransceiver(
    maxChunkSize: 224,
    customHandler: (apdu) {
      final hex = _bytesHex(apdu);
      // 1. Plaintext SELECT EF.CardAccess (01 1C) & READ BINARY
      if (cardSmKeys == null) {
        if (hex == '00A4020C02011C') return Uint8List.fromList([0x90, 0x00]);
        if (hex == '00B0000080') {
          return Uint8List.fromList([...cardAccess, 0x62, 0x82]);
        }
        // BAC ditolak (chip mewajibkan PACE)
        if (hex == '00A4040C07A0000002471001') return Uint8List.fromList([0x69, 0x82]);
        if (hex == '0084000008' || apdu[1] == 0x82) {
          return Uint8List.fromList([0x69, 0x82]);
        }

        // MSE:Set AT (00 22 C1 A4)
        if (apdu[0] == 0x00 && apdu[1] == 0x22 && apdu[2] == 0xC1 && apdu[3] == 0xA4) {
          final body = apdu.sublist(5, 5 + apdu[4]);
          int idx = 0;
          while (idx < body.length) {
            final tlv = ApduService.parseBerTlv(body, idx)!;
            if (tlv.tag == 0x80) rawOidBytes = tlv.value;
            idx += tlv.totalLength;
          }
          return Uint8List.fromList([0x90, 0x00]);
        }

        // GENERAL AUTHENTICATE (INS = 0x86)
        if (apdu[1] == 0x86) {
          final body = apdu.sublist(5, 5 + apdu[4]);
          final outer = ApduService.parseBerTlv(body, 0)!;
          // Step 1: 7C 00 -> kembalikan 7C -> 80 <encryptedNonce>
          if (outer.value.isEmpty) {
            cardNonce = Uint8List.fromList(List.generate(16, (i) => (i * 19 + 0x11) & 0xFF));
            final encNonce = PaceCrypto.aesCbcEncrypt(kPi, Uint8List(16), cardNonce!);
            final resp7c = ApduService.buildTlv(0x7C, ApduService.buildTlv(0x80, encNonce));
            return Uint8List.fromList([...resp7c, 0x90, 0x00]);
          }
          final inner = ApduService.parseBerTlv(outer.value, 0)!;
          // Step 2: 7C -> 81 <PK_Map_IFD> -> kembalikan 7C -> 82 <PK_Map_ICC>
          if (inner.tag == 0x81) {
            final pkMapIfd = PaceCrypto.decodeEcPoint(inner.value, baseDomain);
            cardSkMap = PaceCrypto.generateRandomScalar(baseDomain.n);
            final pkMapIcc = (baseDomain.G * cardSkMap!)!;
            mappedDomain = PaceCrypto.computeGenericMappingDomain(
              baseParams: baseDomain,
              nonceBytes: cardNonce!,
              mappingPrivateKey: cardSkMap!,
              peerMappingPublicKey: pkMapIfd,
            );
            final resp7c = ApduService.buildTlv(
              0x7C,
              ApduService.buildTlv(0x82, PaceCrypto.encodeEcPoint(pkMapIcc, baseDomain)),
            );
            return Uint8List.fromList([...resp7c, 0x90, 0x00]);
          }
          // Step 3: 7C -> 83 <PK_IFD> -> kembalikan 7C -> 84 <PK_ICC>
          if (inner.tag == 0x83) {
            terminalPkEphBytes = inner.value;
            final pkIfd = PaceCrypto.decodeEcPoint(inner.value, mappedDomain!);
            cardSkEph = PaceCrypto.generateRandomScalar(mappedDomain!.n);
            final pkIcc = (mappedDomain!.G * cardSkEph!)!;
            cardPkEphBytes = PaceCrypto.encodeEcPoint(pkIcc, mappedDomain!);
            final sharedK = PaceCrypto.computeEcdhSharedSecretX(
              privateKey: cardSkEph!,
              peerPublicKey: pkIfd,
              params: mappedDomain!,
            );
            cardSmKeys = BacSessionKeys(
              ksEnc: PaceCrypto.deriveAesKey(sharedK, 1, cipher),
              ksMac: PaceCrypto.deriveAesKey(sharedK, 2, cipher),
              ssc: Uint8List(16),
              cipherAlgorithm: cipher,
            );
            final resp7c = ApduService.buildTlv(
              0x7C,
              ApduService.buildTlv(0x84, cardPkEphBytes!),
            );
            return Uint8List.fromList([...resp7c, 0x90, 0x00]);
          }
          return Uint8List.fromList([0x6A, 0x80]);
        }
        return Uint8List.fromList([0x69, 0x82]);
      }

      // Step 4 GENERAL AUTHENTICATE masih plaintext sebelum SM aktif untuk command berikutnya
      if (!aidSelectedUnderSm && apdu[0] == 0x00 && apdu[1] == 0x86) {
        final body = apdu.sublist(5, 5 + apdu[4]);
        final outer = ApduService.parseBerTlv(body, 0)!;
        final inner = ApduService.parseBerTlv(outer.value, 0)!;
        if (inner.tag == 0x85) {
          final expectedTIfd = PaceCrypto.computeAuthToken(
            ksMac: cardSmKeys!.ksMac,
            rawOidBytes: rawOidBytes!,
            uncompressedPublicKeyBytes: cardPkEphBytes!,
          );
          if (!bytesEqual(inner.value, expectedTIfd)) {
            return Uint8List.fromList([0x63, 0x00]);
          }
          final tIcc = PaceCrypto.computeAuthToken(
            ksMac: cardSmKeys!.ksMac,
            rawOidBytes: rawOidBytes!,
            uncompressedPublicKeyBytes: terminalPkEphBytes!,
          );
          if (corruptCardToken) {
            tIcc[0] ^= 0xFF;
          }
          final resp7c = ApduService.buildTlv(0x7C, ApduService.buildTlv(0x86, tIcc));
          return Uint8List.fromList([...resp7c, 0x90, 0x00]);
        }
      }

      // Protected AES Secure Messaging APDU
      final keys = cardSmKeys!;
      BacCrypto.incrementSsc(keys.ssc);
      final body = apdu.sublist(5, apdu.length - 1);
      int idx = 0;
      Uint8List? do87Data;
      int le = 0;
      while (idx < body.length) {
        final tlv = ApduService.parseBerTlv(body, idx)!;
        if (tlv.tag == 0x87) {
          final iv = PaceCrypto.aesEcbEncryptBlock(keys.ksEnc, keys.ssc);
          final dec = PaceCrypto.aesCbcDecrypt(keys.ksEnc, iv, tlv.value.sublist(1));
          int pad = dec.length - 1;
          while (pad >= 0 && dec[pad] == 0x00) {
            pad--;
          }
          do87Data = dec.sublist(0, pad);
        } else if (tlv.tag == 0x97) {
          le = tlv.value[0];
        }
        idx += tlv.totalLength;
      }

      if (apdu[1] == 0xA4 && do87Data != null) {
        final dataHex = _bytesHex(do87Data);
        if (dataHex == 'A0000002471001') {
          aidSelectedUnderSm = true;
          return wrapAesSmResp(null, 0x90, 0x00, keys);
        }
        if (dataHex == '011E') activeFile = efCom;
        if (dataHex == '0101') activeFile = dg1;
        if (dataHex == '0102') activeFile = dg2;
        if (dataHex == '011D') activeFile = sod;
        return wrapAesSmResp(null, 0x90, 0x00, keys);
      }
      if (apdu[1] == 0xB0) {
        final offset = (apdu[2] << 8) | apdu[3];
        final end = offset + le > activeFile.length ? activeFile.length : offset + le;
        final slice = activeFile.sublist(offset, end);
        final isLast = end >= activeFile.length;
        return wrapAesSmResp(slice, isLast ? 0x62 : 0x90, isLast ? 0x82 : 0x00, keys);
      }
      return wrapAesSmResp(null, 0x6D, 0x00, keys);
    },
  );
}

class _InMemoryPhotoKeyStore implements PassportPhotoKeyStore {
  final Map<String, String> data = <String, String>{};

  @override
  Future<String?> read(String key) async => data[key];

  @override
  Future<void> write(String key, String value) async {
    data[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    data.remove(key);
  }
}

bool _containsSubsequence(List<int> haystack, List<int> needle) {
  if (needle.isEmpty || haystack.length < needle.length) return false;
  for (int i = 0; i <= haystack.length - needle.length; i++) {
    bool match = true;
    for (int j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) {
        match = false;
        break;
      }
    }
    if (match) return true;
  }
  return false;
}

class _InMemoryCscaAssetBundle extends CachingAssetBundle {
  final Map<String, Uint8List> binaryAssets;
  final Map<String, String> stringAssets;

  _InMemoryCscaAssetBundle({
    this.binaryAssets = const {},
    this.stringAssets = const {},
  });

  @override
  Future<ByteData> load(String key) async {
    if (key == 'AssetManifest.bin') {
      final manifestMap = <String, List<Map<String, Object>>>{};
      for (final assetKey in {...binaryAssets.keys, ...stringAssets.keys}) {
        manifestMap[assetKey] = [
          <String, Object>{'asset': assetKey},
        ];
      }
      return const StandardMessageCodec().encodeMessage(manifestMap)!;
    }

    final bin = binaryAssets[key];
    if (bin != null) {
      return ByteData.sublistView(bin);
    }
    final str = stringAssets[key];
    if (str != null) {
      return ByteData.sublistView(Uint8List.fromList(utf8.encode(str)));
    }
    throw StateError('Asset not found: $key');
  }
}

MemoryIsoDepTransceiver _buildBacCardTransceiver({
  required MrzParseResult mrz,
  required Uint8List efCom,
  required Uint8List dg1,
  required Uint8List dg2,
  required Uint8List sod,
  bool missingEfCom = false,
  bool missingDg2 = false,
  bool throwTagLostOnEfCom = false,
  bool rejectAuthOnEfCom = false,
}) {
  final kseed = BacCrypto.deriveBacSeedFromMrz(
    documentNumber: mrz.rawDocumentNumber + mrz.rawDocumentNumberCheckDigit,
    birthDate: mrz.rawBirthDate + mrz.rawBirthDateCheckDigit,
    expiryDate: mrz.rawExpiryDate + mrz.rawExpiryDateCheckDigit,
  );
  final kenc = BacCrypto.deriveBacKey(kseed, 1);
  final kmac = BacCrypto.deriveBacKey(kseed, 2);
  final rndIcc = Uint8List.fromList([0x46, 0x08, 0xF9, 0x19, 0x88, 0x70, 0x22, 0x12]);
  final kIcc = Uint8List.fromList(List.generate(16, (i) => (i + 0x21) & 0xFF));
  BacSessionKeys? cardKeys;
  Uint8List activeFile = efCom;

  Uint8List wrapSm(Uint8List? plainData, int sw1, int sw2, BacSessionKeys keys) {
    BacCrypto.incrementSsc(keys.ssc);
    Uint8List? do87;
    if (plainData != null && plainData.isNotEmpty) {
      final padLen = 8 - (plainData.length % 8);
      final padded = Uint8List(plainData.length + padLen);
      padded.setAll(0, plainData);
      padded[plainData.length] = 0x80;
      final enc = BacCrypto.des3CbcEncrypt(keys.ksEnc, Uint8List(8), padded);
      do87 = ApduService.buildTlv(0x87, Uint8List.fromList([0x01, ...enc]));
    }
    final do99 = Uint8List.fromList([0x99, 0x02, sw1, sw2]);
    final macInput = BytesBuilder()..add(keys.ssc);
    if (do87 != null) macInput.add(do87);
    macInput.add(do99);
    final do8E = ApduService.buildTlv(0x8E, BacCrypto.retailMac(keys.ksMac, macInput.toBytes()));
    final outerSw1 = (sw1 == 0x62 && sw2 == 0x82) ? 0x62 : 0x90;
    final outerSw2 = (sw1 == 0x62 && sw2 == 0x82) ? 0x82 : 0x00;
    return Uint8List.fromList([if (do87 != null) ...do87, ...do99, ...do8E, outerSw1, outerSw2]);
  }

  return MemoryIsoDepTransceiver(
    customHandler: (apdu) {
      final hex = apdu.map((b) => b.toRadixString(16).padLeft(2, '0')).join('').toUpperCase();
      if (hex == '00A4020C02011C') return Uint8List.fromList([0x6A, 0x82]);
      if (hex == '00A4040C07A0000002471001') return Uint8List.fromList([0x90, 0x00]);
      if (hex == '0084000008') return Uint8List.fromList([...rndIcc, 0x90, 0x00]);
      if (apdu[1] == 0x82) {
        final dec = BacCrypto.des3CbcDecrypt(kenc, Uint8List(8), apdu.sublist(5, 37));
        final rndIfd = dec.sublist(0, 8);
        final kIfd = dec.sublist(16, 32);
        cardKeys = BacCrypto.computeSessionKeys(kIfd: kIfd, kIcc: kIcc, rndIcc: rndIcc, rndIfd: rndIfd);
        final eIcc = BacCrypto.des3CbcEncrypt(kenc, Uint8List(8), Uint8List.fromList([...rndIcc, ...rndIfd, ...kIcc]));
        final mIcc = BacCrypto.retailMac(kmac, eIcc);
        return Uint8List.fromList([...eIcc, ...mIcc, 0x90, 0x00]);
      }
      final keys = cardKeys!;
      BacCrypto.incrementSsc(keys.ssc);
      final body = apdu.sublist(5, apdu.length - 1);
      int idx = 0;
      Uint8List? do87Data;
      int le = 0;
      while (idx < body.length) {
        final tlv = ApduService.parseTlv(body, idx)!;
        if (tlv.tag == 0x87) {
          final dec = BacCrypto.des3CbcDecrypt(keys.ksEnc, Uint8List(8), tlv.value.sublist(1));
          int pad = dec.length - 1;
          while (pad >= 0 && dec[pad] == 0x00) {
            pad--;
          }
          do87Data = dec.sublist(0, pad);
        } else if (tlv.tag == 0x97) {
          le = tlv.value[0];
        }
        idx += tlv.totalLength;
      }
      if (apdu[1] == 0xA4 && do87Data != null) {
        final fidHex = do87Data.map((b) => b.toRadixString(16).padLeft(2, '0')).join('').toUpperCase();
        if (fidHex == '011E') {
          if (throwTagLostOnEfCom) {
            throw const NfcTagLost('Tag lost during EF.COM SELECT');
          }
          if (rejectAuthOnEfCom) {
            return Uint8List.fromList([0x69, 0x82]);
          }
          if (missingEfCom) {
            return wrapSm(null, 0x6A, 0x82, keys);
          }
          activeFile = efCom;
        }
        if (fidHex == '0101') activeFile = dg1;
        if (fidHex == '0102') {
          if (missingDg2) {
            return wrapSm(null, 0x6A, 0x82, keys);
          }
          activeFile = dg2;
        }
        if (fidHex == '011D') activeFile = sod;
        return wrapSm(null, 0x90, 0x00, keys);
      }
      if (apdu[1] == 0xB0) {
        final offset = (apdu[2] << 8) | apdu[3];
        final end = offset + le > activeFile.length ? activeFile.length : offset + le;
        final slice = activeFile.sublist(offset, end);
        final isLast = end >= activeFile.length;
        return wrapSm(slice, isLast ? 0x62 : 0x90, isLast ? 0x82 : 0x00, keys);
      }
      return wrapSm(null, 0x6D, 0x00, keys);
    },
  );
}

class _FakeJp2Decoder implements Jpeg2000PlatformDecoder {
  final Uint8List pngResponse;
  int callCount = 0;

  _FakeJp2Decoder(this.pngResponse);

  @override
  Future<Uint8List> decodeToPng(Uint8List jp2Bytes) async {
    callCount++;
    return pngResponse;
  }
}

bool bytesEqual(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
