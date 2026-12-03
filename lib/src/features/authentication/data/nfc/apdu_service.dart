// lib/src/features/authentication/data/nfc/apdu_service.dart

import 'dart:typed_data';
import 'package:qrypta/src/core/error/app_failure.dart';
import 'package:qrypta/src/features/authentication/data/nfc/bac_crypto.dart';
import 'package:qrypta/src/features/authentication/data/nfc/iso_dep_transceiver.dart';
import 'package:qrypta/src/features/authentication/data/nfc/pace_crypto.dart';
import 'package:qrypta/src/features/authentication/domain/models/nfc_passport_models.dart';

/// Service penanganan format APDU pintar ISO 7816-4 dan enkapsulasi Secure Messaging (SM) ICAO Doc 9303 Part 11.
class ApduService {
  /// AID resmi e-Passport ICAO (A0000002471001).
  static final Uint8List passportAid = Uint8List.fromList([
    0xA0, 0x00, 0x00, 0x02, 0x47, 0x10, 0x01,
  ]);

  /// File ID untuk Elementary Files ePassport:
  static final Uint8List fileIdEfCardAccess = Uint8List.fromList([0x01, 0x1C]);
  static final Uint8List fileIdEfCom        = Uint8List.fromList([0x01, 0x1E]);
  static final Uint8List fileIdDg1          = Uint8List.fromList([0x01, 0x01]);
  static final Uint8List fileIdDg2          = Uint8List.fromList([0x01, 0x02]);
  static final Uint8List fileIdEfSod        = Uint8List.fromList([0x01, 0x1D]);

  /// Mencoba mendeteksi dukungan atau kewajiban protokol PACE (SAC) pada chip paspor
  /// melalui pembacaan EF.CardAccess (File ID 01 1C) sebelum atau sesudah autentikasi.
  static Future<PaceInfo?> detectPaceSupport(IsoDepTransceiver transceiver) async {
    try {
      // 1. SELECT FILE (01 1C - EF.CardAccess)
      final selectApdu = Uint8List.fromList([
        0x00, 0xA4, 0x02, 0x0C, 0x02, ...fileIdEfCardAccess,
      ]);
      final selectResp = await transceiver.transceive(selectApdu);
      if (selectResp.length < 2) return null;
      final sw1 = selectResp[selectResp.length - 2];
      final sw2 = selectResp[selectResp.length - 1];
      if (sw1 != 0x90 || sw2 != 0x00) {
        return null;
      }

      // 2. READ BINARY (baca hingga 128 byte pertama EF.CardAccess; dukung 6282 EOF & 6Cxx)
      final readApdu = Uint8List.fromList([
        0x00, 0xB0, 0x00, 0x00, 0x80,
      ]);
      var readResp = await transceiver.transceive(readApdu);
      if (readResp.length < 2) return null;
      var rsw1 = readResp[readResp.length - 2];
      var rsw2 = readResp[readResp.length - 1];
      if (rsw1 == 0x6C) {
        readResp = await transceiver.transceive(
          Uint8List.fromList([0x00, 0xB0, 0x00, 0x00, rsw2]),
        );
        if (readResp.length < 2) return null;
        rsw1 = readResp[readResp.length - 2];
        rsw2 = readResp[readResp.length - 1];
      }
      final isOkOrEof = (rsw1 == 0x90 && rsw2 == 0x00) || (rsw1 == 0x62 && rsw2 == 0x82);
      if (!isOkOrEof) {
        return null;
      }
      final rawBytes = readResp.sublist(0, readResp.length - 2);
      return PaceInfo.parseFromBytes(rawBytes);
    } on Object {
      return null;
    }
  }

  /// Memilih aplikasi ICAO ePassport melalui AID (SELECT APPLICATION by Name).
  /// Mendukung mode plaintext maupun Secure Messaging (PACE/BAC).
  static Future<void> selectPassportApplication(
    IsoDepTransceiver transceiver, [
    BacSessionKeys? sessionKeys,
  ]) async {
    // CLA=00, INS=A4, P1=04, P2=0C, Lc=07, Data=A0000002471001
    final apdu = Uint8List.fromList([
      0x00, 0xA4, 0x04, 0x0C, passportAid.length, ...passportAid,
    ]);
    final resp = await _transceiveWrapped(transceiver, apdu, sessionKeys);
    _assertStatusWord(resp, 'Select ePassport application (AID: A0000002471001)');
  }

  /// Meminta bilangan acak 8-byte dari chip paspor (GET CHALLENGE).
  static Future<Uint8List> getChallenge(IsoDepTransceiver transceiver) async {
    // CLA=00, INS=84, P1=00, P2=00, Le=08
    final apdu = Uint8List.fromList([0x00, 0x84, 0x00, 0x00, 0x08]);
    final resp = await transceiver.transceive(apdu);
    _assertStatusWord(resp, 'GET CHALLENGE');
    if (resp.length < 10) {
      throw const NfcApduException('Panjang respons GET CHALLENGE kurang dari 8 byte');
    }
    return resp.sublist(0, 8);
  }

  /// Mengirimkan perintah EXTERNAL AUTHENTICATE dengan payload data 40 byte.
  static Future<Uint8List> externalAuthenticate(
    IsoDepTransceiver transceiver,
    Uint8List authData40,
  ) async {
    // CLA=00, INS=82, P1=00, P2=00, Lc=28 (40), Data=..., Le=28
    final apdu = Uint8List.fromList([
      0x00, 0x82, 0x00, 0x00, authData40.length, ...authData40, 0x28,
    ]);
    final resp = await transceiver.transceive(apdu);
    _assertStatusWord(resp, 'EXTERNAL AUTHENTICATE');
    if (resp.length < 42) {
      throw const NfcBacFailed('Panjang kriptogram balasan EXTERNAL AUTHENTICATE tidak valid');
    }
    return resp.sublist(0, 40);
  }

  /// Membaca file utuh secara lengkap (EF.COM, DG1, DG2, EF.SOD) dengan adaptive chunking dan Secure Messaging.
  static Future<Uint8List> readFullElementaryFile(
    IsoDepTransceiver transceiver,
    Uint8List fileId,
    BacSessionKeys? sessionKeys, {
    void Function(int bytesRead, int totalBytes)? onProgress,
  }) async {
    // 1. SELECT FILE
    await selectFile(transceiver, fileId, sessionKeys);

    // 2. Baca hingga 8 byte pertama untuk mem-parsing tag (1/multi-byte) dan panjang ASN.1 BER-TLV
    const int probeLength = 8;
    final headerProbe = await _readBinaryWithRecovery(
      transceiver,
      0,
      probeLength,
      sessionKeys,
      allowEofWarning: true,
    );
    if (headerProbe.data.isEmpty) {
      throw const NfcApduException('Header ASN.1 file paspor kosong');
    }

    // Hitung panjang file penuh dari header ASN.1 secara ketat (mendukung 0x81, 0x82, 0x83)
    final headerInfo = extractAsn1HeaderInfo(headerProbe.data);
    final int totalLength = headerInfo.totalLength;

    final buffer = BytesBuilder();
    if (headerProbe.data.length >= totalLength) {
      final exact = headerProbe.data.sublist(0, totalLength);
      onProgress?.call(totalLength, totalLength);
      return exact;
    }

    if (headerProbe.isEof) {
      throw NfcApduException(
        'Chip melaporkan EOF prematur pada header file (${headerProbe.data.length}/$totalLength byte)',
        0x62,
        0x82,
      );
    }

    buffer.add(headerProbe.data);
    int currentOffset = headerProbe.data.length;
    onProgress?.call(currentOffset, totalLength);

    int chunkSize = (await transceiver.getMaxChunkSize()).clamp(32, 224);

    while (currentOffset < totalLength) {
      final int remaining = totalLength - currentOffset;
      final int toRead = remaining > chunkSize ? chunkSize : remaining;

      ({Uint8List data, bool isEof}) chunk;
      try {
        chunk = await _readBinaryWithRecovery(
          transceiver,
          currentOffset,
          toRead,
          sessionKeys,
          allowEofWarning: true,
        );
      } on NfcApduException catch (e) {
        if (e.sw1 == 0x67 && chunkSize > 32) {
          chunkSize = _shrinkChunkSize(chunkSize);
          continue;
        }
        rethrow;
      } on RequestTimeout {
        if (chunkSize > 32) {
          chunkSize = _shrinkChunkSize(chunkSize);
          continue;
        }
        rethrow;
      }

      if (chunk.data.isEmpty) {
        throw NfcApduException(
          'Membaca binary berhenti prematur pada offset $currentOffset ($currentOffset/$totalLength byte)',
        );
      }

      final int bytesNeeded = totalLength - currentOffset;
      final Uint8List effectiveChunk = chunk.data.length > bytesNeeded
          ? chunk.data.sublist(0, bytesNeeded)
          : chunk.data;

      buffer.add(effectiveChunk);
      currentOffset += effectiveChunk.length;
      onProgress?.call(currentOffset, totalLength);

      if (chunk.isEof && currentOffset < totalLength) {
        throw NfcApduException(
          'Chip melaporkan EOF prematur (Status 6282) pada $currentOffset/$totalLength byte',
          0x62,
          0x82,
        );
      }
    }

    return buffer.toBytes();
  }

  static int _shrinkChunkSize(int current) {
    if (current > 128) return 128;
    if (current > 112) return 112;
    if (current > 64) return 64;
    return 32;
  }

  /// Memilih file berdasarkan File ID (2 byte).
  static Future<void> selectFile(
    IsoDepTransceiver transceiver,
    Uint8List fileId,
    BacSessionKeys? sessionKeys,
  ) async {
    // CLA=00, INS=A4, P1=02, P2=0C, Lc=02, Data=fileId
    final rawCommand = Uint8List.fromList([
      0x00, 0xA4, 0x02, 0x0C, 0x02, ...fileId,
    ]);
    final response = await _transceiveWrapped(transceiver, rawCommand, sessionKeys);
    _assertStatusWord(response, 'SELECT FILE (${_bytesToHex(fileId)})');
  }

  /// Membaca potongan byte data (READ BINARY) pada [offset] sepanjang [length].
  /// Mendukung offset standar <= 32767 (INS 0xB0) dan offset > 32767 (odd-INS 0xB1 + DO'54),
  /// serta pemulihan SW 6Cxx (wrong Le) dan SW 6282 (EOF warning).
  static Future<Uint8List> readBinary(
    IsoDepTransceiver transceiver,
    int offset,
    int length,
    BacSessionKeys? sessionKeys,
  ) async {
    final res = await _readBinaryWithRecovery(
      transceiver,
      offset,
      length,
      sessionKeys,
      allowEofWarning: true,
    );
    return res.data;
  }

  static Future<({Uint8List data, bool isEof})> _readBinaryWithRecovery(
    IsoDepTransceiver transceiver,
    int offset,
    int length,
    BacSessionKeys? sessionKeys, {
    required bool allowEofWarning,
  }) async {
    try {
      return await _readBinarySingle(
        transceiver,
        offset,
        length,
        sessionKeys,
        allowEofWarning: allowEofWarning,
      );
    } on NfcApduException catch (e) {
      // SW 6C XX: Wrong Le, kartu memberi tahu panjang exact XX yang tersedia
      if (e.sw1 == 0x6C && e.sw2 != null) {
        final int exactLe = e.sw2 == 0 ? 256 : e.sw2!;
        if (exactLe > 0 && exactLe <= 255 && exactLe != length) {
          return await _readBinarySingle(
            transceiver,
            offset,
            exactLe,
            sessionKeys,
            allowEofWarning: allowEofWarning,
          );
        }
      }
      rethrow;
    }
  }

  static Future<({Uint8List data, bool isEof})> _readBinarySingle(
    IsoDepTransceiver transceiver,
    int offset,
    int length,
    BacSessionKeys? sessionKeys, {
    required bool allowEofWarning,
  }) async {
    final Uint8List rawCommand;
    if (offset <= 0x7FFF) {
      // Bit-8 P1 wajib 0 untuk offset READ BINARY (INS 0xB0) sesuai ISO 7816-4
      final p1 = (offset >> 8) & 0x7F;
      final p2 = offset & 0xFF;
      rawCommand = Uint8List.fromList([0x00, 0xB0, p1, p2, length]);
    } else {
      // Extended offset > 32767 byte menggunakan odd-INS 0xB1 + Data Object 0x54
      final offsetBytes = offset <= 0xFFFF
          ? Uint8List.fromList([(offset >> 8) & 0xFF, offset & 0xFF])
          : Uint8List.fromList([
              (offset >> 16) & 0xFF,
              (offset >> 8) & 0xFF,
              offset & 0xFF,
            ]);
      final do54 = buildTlv(0x54, offsetBytes);
      rawCommand = Uint8List.fromList([
        0x00,
        0xB1,
        0x00,
        0x00,
        do54.length,
        ...do54,
        length,
      ]);
    }

    final response = await _transceiveWrapped(
      transceiver,
      rawCommand,
      sessionKeys,
      allowEofWarning: allowEofWarning,
    );
    if (response.length < 2) {
      throw const NfcApduException('READ BINARY gagal: panjang respons terlalu pendek');
    }
    final sw1 = response[response.length - 2];
    final sw2 = response[response.length - 1];
    final bool isEof = sw1 == 0x62 && sw2 == 0x82;
    if (!isEof) {
      _assertStatusWord(response, 'READ BINARY (offset: $offset, len: $length)');
    }
    return (
      data: response.sublist(0, response.length - 2),
      isEof: isEof,
    );
  }

  /// Mengirim APDU dengan atau tanpa proteksi Secure Messaging (SM).
  static Future<Uint8List> _transceiveWrapped(
    IsoDepTransceiver transceiver,
    Uint8List plainApdu,
    BacSessionKeys? keys, {
    bool allowEofWarning = false,
  }) async {
    if (keys == null) {
      return await transceiver.transceive(plainApdu);
    }
    // Bila Secure Messaging aktif, enkapsulasi APDU dengan DO'87, DO'97, dan DO'8E
    final protectedApdu = _wrapSecureMessaging(plainApdu, keys);
    final protectedResp = await transceiver.transceive(protectedApdu);
    return _unwrapSecureMessaging(
      protectedResp,
      keys,
      allowEofWarning: allowEofWarning,
    );
  }

  /// Wrapper publik untuk pengujian unit Secure Messaging ICAO 9303 Part 11.
  static Uint8List wrapSecureMessaging(Uint8List plainApdu, BacSessionKeys keys) =>
      _wrapSecureMessaging(plainApdu, keys);

  /// Unwrapper publik untuk pengujian unit Secure Messaging ICAO 9303 Part 11.
  static Uint8List unwrapSecureMessaging(Uint8List protectedResp, BacSessionKeys keys) =>
      _unwrapSecureMessaging(protectedResp, keys);

  /// Membungkus APDU plaintext menjadi protected APDU dengan Secure Messaging ICAO 9303 Part 11
  /// (mendukung 3DES-CBC + Retail MAC untuk BAC maupun AES-CBC + AES-CMAC untuk PACE).
  static Uint8List _wrapSecureMessaging(Uint8List plainApdu, BacSessionKeys keys) {
    final int cla = plainApdu[0] | 0x0C; // Masked CLA
    final int ins = plainApdu[1];
    final int p1 = plainApdu[2];
    final int p2 = plainApdu[3];
    final bool useAes = keys.cipherAlgorithm.isAes;
    final int blockSize = keys.cipherAlgorithm.blockSize;

    // 1. Inkrementasi SSC sebelum enkripsi (IV AES = E(KSenc, SSC)) dan MAC
    BacCrypto.incrementSsc(keys.ssc);

    final builder = BytesBuilder();
    // 2. Kriptogram data (DO'87) bila ada data
    bool hasData = plainApdu.length > 5;
    Uint8List? do87;
    if (hasData) {
      final lc = plainApdu[4];
      final data = plainApdu.sublist(5, 5 + lc);
      // Padding method 2 (kelipatan 8 byte untuk 3DES, 16 byte untuk AES)
      final padLen = blockSize - (data.length % blockSize);
      final paddedData = Uint8List(data.length + padLen);
      paddedData.setAll(0, data);
      paddedData[data.length] = 0x80;

      final Uint8List encrypted;
      if (useAes) {
        final iv = PaceCrypto.aesEcbEncryptBlock(keys.ksEnc, keys.ssc);
        encrypted = PaceCrypto.aesCbcEncrypt(keys.ksEnc, iv, paddedData);
      } else {
        // IV untuk 3DES dalam ICAO Doc 9303 Part 11 Lampiran D.4 SELALU 8 byte nol
        encrypted = BacCrypto.des3CbcEncrypt(keys.ksEnc, Uint8List(8), paddedData);
      }

      final do87Payload = Uint8List.fromList([0x01, ...encrypted]); // 0x01 = padding indicator
      do87 = buildTlv(0x87, do87Payload);
      builder.add(do87);
    }

    // 3. Le (DO'97) bila ada Le di akhir
    Uint8List? do97;
    if (plainApdu.length == 5 || (hasData && plainApdu.length > 5 + plainApdu[4])) {
      final int le = plainApdu.last;
      do97 = buildTlv(0x97, Uint8List.fromList([le]));
      builder.add(do97);
    }

    // 4. Hitung MAC (DO'8E): Retail MAC (BAC) atau AES-CMAC (PACE)
    // Data to MAC: SSC || Padded Masked Header (8/16 byte) || DO87 || DO97
    final macInputBuilder = BytesBuilder();
    macInputBuilder.add(keys.ssc);
    macInputBuilder.add([cla, ins, p1, p2, 0x80]);
    for (int i = 5; i < blockSize; i++) {
      macInputBuilder.addByte(0x00);
    }
    if (do87 != null) macInputBuilder.add(do87);
    if (do97 != null) macInputBuilder.add(do97);

    final macInput = macInputBuilder.toBytes();
    final mac = useAes
        ? PaceCrypto.aesCmac(keys.ksMac, macInput, tagLength: 8)
        : BacCrypto.retailMac(keys.ksMac, macInput);
    final do8E = buildTlv(0x8E, mac);
    builder.add(do8E);

    final body = builder.toBytes();
    return Uint8List.fromList([
      cla, ins, p1, p2, body.length, ...body, 0x00, // Le=00
    ]);
  }

  /// Membuka Secure Messaging pada respons kartu pintar dengan BER-TLV parser dan verifikasi MAC.
  static Uint8List _unwrapSecureMessaging(
    Uint8List protectedResp,
    BacSessionKeys keys, {
    bool allowEofWarning = false,
  }) {
    if (protectedResp.length < 2) {
      throw const NfcApduException('Panjang respons APDU kartu pintar tidak valid (< 2 byte)');
    }
    final int sw1 = protectedResp[protectedResp.length - 2];
    final int sw2 = protectedResp[protectedResp.length - 1];
    final bool isOuterEof = allowEofWarning && sw1 == 0x62 && sw2 == 0x82;

    if ((sw1 != 0x90 || sw2 != 0x00) && !isOuterEof) {
      final swHex = '${sw1.toRadixString(16).padLeft(2, '0')}${sw2.toRadixString(16).padLeft(2, '0')}'.toUpperCase();
      if (sw1 == 0x69 && sw2 == 0x82) {
        throw const NfcBacFailed('Autentikasi chip paspor ditolak (Status 6982: Security status not satisfied)');
      }
      if (sw1 == 0x69 && sw2 == 0x88) {
        throw NfcApduException('Integritas SM ditolak kartu (Status 6988: SM data object incorrect / MAC mismatch)', sw1, sw2);
      }
      if (sw1 == 0x69 && sw2 == 0x87) {
        throw NfcApduException('Struktur SM ditolak kartu (Status 6987: Expected SM data object missing)', sw1, sw2);
      }
      throw NfcApduException('Chip paspor mengembalikan status penolakan APDU (Status $swHex)', sw1, sw2);
    }

    // Inkrementasi SSC untuk verifikasi response MAC
    BacCrypto.incrementSsc(keys.ssc);

    // Parse DO'87, DO'99, DO'8E dari protected response menggunakan ASN.1 BER-TLV parser
    int idx = 0;
    Uint8List? encData;
    Uint8List? rawDo87;
    Uint8List? rawDo99;
    Uint8List? cardMac;
    final tlvData = protectedResp.sublist(0, protectedResp.length - 2);

    while (idx < tlvData.length) {
      final tlv = parseTlv(tlvData, idx);
      if (tlv == null) break;
      if (tlv.tag == 0x87) {
        rawDo87 = tlvData.sublist(idx, idx + tlv.totalLength);
        // val[0] = padding indicator, val[1..] = ciphertext
        if (tlv.value.isNotEmpty) {
          encData = tlv.value.sublist(1);
        }
      } else if (tlv.tag == 0x99) {
        rawDo99 = tlvData.sublist(idx, idx + tlv.totalLength);
      } else if (tlv.tag == 0x8E) {
        cardMac = tlv.value;
      }
      idx += tlv.totalLength;
    }

    // Verifikasi MAC (Retail MAC untuk 3DES atau AES-CMAC untuk PACE) jika ada DO'8E & DO'99
    final bool useAes = keys.cipherAlgorithm.isAes;
    if (cardMac != null && rawDo99 != null) {
      final macInputBuilder = BytesBuilder();
      macInputBuilder.add(keys.ssc);
      if (rawDo87 != null) macInputBuilder.add(rawDo87);
      macInputBuilder.add(rawDo99);
      final macInput = macInputBuilder.toBytes();
      final expectedMac = useAes
          ? PaceCrypto.aesCmac(keys.ksMac, macInput, tagLength: 8)
          : BacCrypto.retailMac(keys.ksMac, macInput);
      if (!_constantTimeEquals(cardMac, expectedMac)) {
        throw const NfcApduException('Verifikasi MAC respons chip paspor gagal (Integritas APDU terganggu)');
      }
    }

    int effectiveSw1 = sw1;
    int effectiveSw2 = sw2;
    if (rawDo99 != null && rawDo99.length >= 4) {
      final doSw1 = rawDo99[2];
      final doSw2 = rawDo99[3];
      final bool isInnerEof = allowEofWarning && doSw1 == 0x62 && doSw2 == 0x82;
      if ((doSw1 != 0x90 || doSw2 != 0x00) && !isInnerEof) {
        final doSwHex = '${doSw1.toRadixString(16).padLeft(2, '0')}${doSw2.toRadixString(16).padLeft(2, '0')}'.toUpperCase();
        throw NfcApduException('Perintah APDU chip paspor ditolak (Status $doSwHex)', doSw1, doSw2);
      }
      effectiveSw1 = doSw1;
      effectiveSw2 = doSw2;
    }

    // Bila ada data terenkripsi (DO'87), dekripsi dengan KSenc
    if (encData != null && encData.isNotEmpty) {
      final Uint8List decryptedPadded;
      if (useAes) {
        final iv = PaceCrypto.aesEcbEncryptBlock(keys.ksEnc, keys.ssc);
        decryptedPadded = PaceCrypto.aesCbcDecrypt(keys.ksEnc, iv, encData);
      } else {
        decryptedPadded = BacCrypto.des3CbcDecrypt(keys.ksEnc, Uint8List(8), encData);
      }
      // Hapus padding method 2 (cari byte 0x80 dari belakang)
      int padIndex = decryptedPadded.length - 1;
      while (padIndex >= 0 && decryptedPadded[padIndex] == 0x00) {
        padIndex--;
      }
      if (padIndex < 0 || decryptedPadded[padIndex] != 0x80) {
        throw const NfcApduException('Padding Method 2 pada respons chip paspor rusak');
      }
      final plainData = decryptedPadded.sublist(0, padIndex);
      return Uint8List.fromList([...plainData, effectiveSw1, effectiveSw2]);
    }

    // Transparan untuk respons tanpa enkripsi (misal kartu simulasi atau SELECT FILE)
    if (encData == null && rawDo99 == null && cardMac == null && tlvData.isNotEmpty) {
      return Uint8List.fromList([...tlvData, effectiveSw1, effectiveSw2]);
    }

    return Uint8List.fromList([effectiveSw1, effectiveSw2]);
  }

  /// Membangun byte TLV ASN.1 BER-TLV dengan format panjang 1, 2, atau 3 byte yang sah.
  static Uint8List buildTlv(int tag, Uint8List value) {
    final builder = BytesBuilder();
    builder.addByte(tag);
    if (value.length < 0x80) {
      builder.addByte(value.length);
    } else if (value.length <= 0xFF) {
      builder.addByte(0x81);
      builder.addByte(value.length);
    } else {
      builder.addByte(0x82);
      builder.addByte((value.length >> 8) & 0xFF);
      builder.addByte(value.length & 0xFF);
    }
    builder.add(value);
    return builder.toBytes();
  }

  /// Mem-parsing 1 elemen TLV dari buffer [data] pada [offset].
  static ({int tag, Uint8List value, int totalLength})? parseTlv(Uint8List data, int offset) {
    if (offset >= data.length) return null;
    final tag = data[offset];
    int len;
    int headerLen;
    if (offset + 1 >= data.length) return null;
    final firstLenByte = data[offset + 1];
    if (firstLenByte < 0x80) {
      len = firstLenByte;
      headerLen = 2;
    } else if (firstLenByte == 0x81) {
      if (offset + 2 >= data.length) return null;
      len = data[offset + 2];
      headerLen = 3;
    } else if (firstLenByte == 0x82) {
      if (offset + 3 >= data.length) return null;
      len = (data[offset + 2] << 8) | data[offset + 3];
      headerLen = 4;
    } else {
      return null;
    }
    final valStart = offset + headerLen;
    final valEnd = valStart + len;
    if (valEnd > data.length) return null;
    return (
      tag: tag,
      value: data.sublist(valStart, valEnd),
      totalLength: headerLen + len,
    );
  }

  static bool _constantTimeEquals(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    int diff = 0;
    for (int i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  /// Mengecek apakah dua byte terakhir adalah SW1=90 SW2=00.
  static void _assertStatusWord(Uint8List response, String operationName) {
    if (response.length < 2) {
      throw NfcApduException('$operationName gagal: panjang respons terlalu pendek');
    }
    final sw1 = response[response.length - 2];
    final sw2 = response[response.length - 1];
    if (sw1 != 0x90 || sw2 != 0x00) {
      if (sw1 == 0x69 && sw2 == 0x82) {
        throw const NfcBacFailed('Autentikasi chip paspor ditolak (Status 6982: Security status not satisfied)');
      }
      throw NfcApduException('$operationName ditolak kartu', sw1, sw2);
    }
  }

  /// Mem-parsing header BER-TLV (tag 1/multi-byte dan length 0x81/0x82/0x83) dari awal elementary file.
  static ({int totalLength, int headerLength}) extractAsn1HeaderInfo(Uint8List header) {
    if (header.length < 2) {
      throw const NfcApduException('Header ASN.1 file paspor terlalu pendek (< 2 byte)');
    }

    int lenOffset = 1;
    if ((header[0] & 0x1F) == 0x1F) {
      // Multi-byte BER-TLV tag
      while (lenOffset < header.length) {
        final int tagByte = header[lenOffset];
        lenOffset++;
        if ((tagByte & 0x80) == 0) break;
      }
    }

    if (lenOffset >= header.length) {
      throw const NfcApduException('Header ASN.1 file paspor terpotong sebelum byte panjang');
    }

    final int lenByte = header[lenOffset];
    if (lenByte < 0x80) {
      final int headerLength = lenOffset + 1;
      return (totalLength: headerLength + lenByte, headerLength: headerLength);
    }

    if (lenByte == 0x80) {
      throw const NfcApduException('Panjang ASN.1 indefinite (0x80) tidak didukung pada file e-Paspor');
    }

    final int numLenBytes = lenByte & 0x7F;
    if (numLenBytes == 0 || numLenBytes > 3) {
      throw NfcApduException('Panjang byte ASN.1 tidak didukung: $numLenBytes byte');
    }

    final int headerLength = lenOffset + 1 + numLenBytes;
    if (header.length < headerLength) {
      throw const NfcApduException('Header panjang ASN.1 file paspor tidak lengkap');
    }

    int contentLength = 0;
    for (int i = 0; i < numLenBytes; i++) {
      contentLength = (contentLength << 8) | header[lenOffset + 1 + i];
    }

    return (
      totalLength: headerLength + contentLength,
      headerLength: headerLength,
    );
  }

  /// Mem-parsing 1 elemen BER-TLV (mendukung tag 1/multi-byte dan panjang 1/2/3/4 byte) dari [data] pada [offset].
  static ({int tag, Uint8List value, int totalLength})? parseBerTlv(Uint8List data, int offset) {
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
    final firstLenByte = data[cursor];
    cursor++;

    int len;
    if (firstLenByte < 0x80) {
      len = firstLenByte;
    } else {
      final numLenBytes = firstLenByte & 0x7F;
      if (numLenBytes == 0 || numLenBytes > 3 || cursor + numLenBytes > data.length) {
        return null;
      }
      len = 0;
      for (int i = 0; i < numLenBytes; i++) {
        len = (len << 8) | data[cursor + i];
      }
      cursor += numLenBytes;
    }

    final valEnd = cursor + len;
    if (valEnd > data.length) return null;

    return (
      tag: tag,
      value: data.sublist(cursor, valEnd),
      totalLength: valEnd - offset,
    );
  }

  static String _bytesToHex(Uint8List bytes) {
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join('').toUpperCase();
  }
}
