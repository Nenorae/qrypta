// lib/src/features/authentication/data/nfc/pace_crypto.dart

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:crypto/crypto.dart' as dart_crypto;
import 'package:pointycastle/export.dart';
import 'package:qrypta/src/core/error/app_failure.dart';
import 'package:qrypta/src/features/authentication/data/nfc/bac_crypto.dart';

/// Primitif kriptografi PACE-ECDH-GM (ICAO Doc 9303 Part 11 & BSI TR-03110):
/// - Derivasi password MRZ ($\pi = \text{SHA-1}(\text{MRZ\_info})$) & $\text{KDF}(K, c)$
/// - AES-ECB / AES-CBC / AES-CMAC (RFC 4493 / NIST SP 800-38B)
/// - Generic Mapping ($\tilde{G} = s \cdot G + H$) pada kurva standar NIST & Brainpool
/// - Token autentikasi mutual `7F49 { 06(OID), 86(PK) }`.
class PaceCrypto {
  static const String oidPaceEcdhGmAes128 = '0.4.0.127.0.7.2.2.4.2.2';
  static const String oidPaceEcdhGmAes192 = '0.4.0.127.0.7.2.2.4.2.3';
  static const String oidPaceEcdhGmAes256 = '0.4.0.127.0.7.2.2.4.2.4';

  static const int passwordRefMrz = 0x01;
  static const int passwordRefCan = 0x02;

  /// Memetakan OID `id-PACE-ECDH-GM-AES-CBC-CMAC-*` ke [SmCipherAlgorithm].
  static SmCipherAlgorithm cipherForOid(String oid) {
    switch (oid) {
      case oidPaceEcdhGmAes128:
        return SmCipherAlgorithm.aes128;
      case oidPaceEcdhGmAes192:
        return SmCipherAlgorithm.aes192;
      case oidPaceEcdhGmAes256:
        return SmCipherAlgorithm.aes256;
      default:
        throw NfcPaceRequired(
          'Mekanisme PACE ($oid) belum didukung oleh terminal',
          protocol: oid,
        );
    }
  }

  /// Panjang kunci simetris AES dalam byte berdasarkan [SmCipherAlgorithm].
  static int aesKeyByteLength(SmCipherAlgorithm cipher) {
    switch (cipher) {
      case SmCipherAlgorithm.aes128:
        return 16;
      case SmCipherAlgorithm.aes192:
        return 24;
      case SmCipherAlgorithm.aes256:
        return 32;
      case SmCipherAlgorithm.des3:
        return 16;
    }
  }

  /// Menurunkan rahasia password MRZ $K = \text{SHA-1}(\text{MRZ\_information})$ (20 byte penuh)
  /// sesuai ICAO Doc 9303 Part 11 §4.4.4.1 & §9.7.1.
  static Uint8List deriveMrzPasswordSecret({
    required String documentNumber,
    required String birthDate,
    required String expiryDate,
  }) {
    final mrzInfo = BacCrypto.buildMrzInformation(
      documentNumber: documentNumber,
      birthDate: birthDate,
      expiryDate: expiryDate,
    );
    return Uint8List.fromList(
      dart_crypto.sha1.convert(utf8.encode(mrzInfo)).bytes,
    );
  }

  /// Menurunkan kunci AES (`KSenc` c=1, `KSmac` c=2, `K_\pi` c=3) sesuai ICAO Doc 9303 Part 11 §9.7.1.
  static Uint8List deriveAesKey(
    Uint8List secret,
    int counter,
    SmCipherAlgorithm cipher,
  ) {
    final input = Uint8List(secret.length + 4);
    input.setAll(0, secret);
    input[secret.length] = (counter >> 24) & 0xFF;
    input[secret.length + 1] = (counter >> 16) & 0xFF;
    input[secret.length + 2] = (counter >> 8) & 0xFF;
    input[secret.length + 3] = counter & 0xFF;

    switch (cipher) {
      case SmCipherAlgorithm.aes128:
        final digest = dart_crypto.sha1.convert(input).bytes;
        return Uint8List.fromList(digest.sublist(0, 16));
      case SmCipherAlgorithm.aes192:
        final digest = dart_crypto.sha256.convert(input).bytes;
        return Uint8List.fromList(digest.sublist(0, 24));
      case SmCipherAlgorithm.aes256:
        final digest = dart_crypto.sha256.convert(input).bytes;
        return Uint8List.fromList(digest.sublist(0, 32));
      case SmCipherAlgorithm.des3:
        throw ArgumentError('deriveAesKey hanya untuk cipher AES PACE');
    }
  }

  /// Mengenkripsi satu blok 16-byte AES-ECB (digunakan untuk menghitung `IV = E(KSenc, SSC)`).
  static Uint8List aesEcbEncryptBlock(Uint8List key, Uint8List block16) {
    if (block16.length != 16) {
      throw ArgumentError('AES-ECB block harus tepat 16 byte');
    }
    final engine = AESEngine()..init(true, KeyParameter(key));
    final out = Uint8List(16);
    engine.processBlock(block16, 0, out, 0);
    return out;
  }

  /// Enkripsi AES-CBC tanpa padding otomatis (panjang [data] wajib kelipatan 16 byte).
  static Uint8List aesCbcEncrypt(
    Uint8List key,
    Uint8List iv16,
    Uint8List data,
  ) {
    if (iv16.length != 16 || data.length % 16 != 0) {
      throw ArgumentError('AES-CBC membutuhkan IV 16 byte dan data kelipatan 16 byte');
    }
    final cipher = CBCBlockCipher(AESEngine())
      ..init(true, ParametersWithIV(KeyParameter(key), iv16));
    final out = Uint8List(data.length);
    for (int i = 0; i < data.length; i += 16) {
      cipher.processBlock(data, i, out, i);
    }
    return out;
  }

  /// Dekripsi AES-CBC tanpa padding otomatis (panjang [data] wajib kelipatan 16 byte).
  static Uint8List aesCbcDecrypt(
    Uint8List key,
    Uint8List iv16,
    Uint8List data,
  ) {
    if (iv16.length != 16 || data.length % 16 != 0) {
      throw ArgumentError('AES-CBC decrypt membutuhkan IV 16 byte dan data kelipatan 16 byte');
    }
    final cipher = CBCBlockCipher(AESEngine())
      ..init(false, ParametersWithIV(KeyParameter(key), iv16));
    final out = Uint8List(data.length);
    for (int i = 0; i < data.length; i += 16) {
      cipher.processBlock(data, i, out, i);
    }
    return out;
  }

  /// Menghitung AES-CMAC (RFC 4493 / NIST SP 800-38B) dengan panjang tag terpotong [tagLength] byte (default 8 byte).
  static Uint8List aesCmac(
    Uint8List key,
    Uint8List data, {
    int tagLength = 8,
  }) {
    if (tagLength <= 0 || tagLength > 16) {
      throw ArgumentError('Panjang tag AES-CMAC harus 1..16 byte');
    }
    // Implementasi RFC 4493 langsung di atas AESEngine untuk menghindari bug inisialisasi IV CMac di PointyCastle.
    final l = aesEcbEncryptBlock(key, Uint8List(16));
    final k1 = _cmacLeftShiftXorRb(l);
    final k2 = _cmacLeftShiftXorRb(k1);

    final bool complete = data.isNotEmpty && (data.length % 16 == 0);
    final int blockCount = data.isEmpty ? 1 : (data.length + 15) ~/ 16;

    final mLast = Uint8List(16);
    final int lastOffset = (blockCount - 1) * 16;
    if (complete) {
      for (int j = 0; j < 16; j++) {
        mLast[j] = data[lastOffset + j] ^ k1[j];
      }
    } else {
      final int remLen = data.length - lastOffset;
      for (int j = 0; j < remLen; j++) {
        mLast[j] = data[lastOffset + j];
      }
      mLast[remLen] = 0x80;
      for (int j = 0; j < 16; j++) {
        mLast[j] ^= k2[j];
      }
    }

    var state = Uint8List(16);
    for (int i = 0; i < blockCount - 1; i++) {
      final int offset = i * 16;
      for (int j = 0; j < 16; j++) {
        state[j] ^= data[offset + j];
      }
      state = aesEcbEncryptBlock(key, state);
    }
    for (int j = 0; j < 16; j++) {
      state[j] ^= mLast[j];
    }
    final fullOut = aesEcbEncryptBlock(key, state);
    return tagLength == 16 ? fullOut : Uint8List.fromList(fullOut.sublist(0, tagLength));
  }

  static Uint8List _cmacLeftShiftXorRb(Uint8List input) {
    final out = Uint8List(16);
    int carry = 0;
    for (int i = 15; i >= 0; i--) {
      final b = input[i];
      out[i] = ((b << 1) & 0xFF) | carry;
      carry = (b & 0x80) != 0 ? 1 : 0;
    }
    if ((input[0] & 0x80) != 0) {
      out[15] ^= 0x87;
    }
    return out;
  }

  /// Mengembalikan parameter domain kurva eliptik standar ICAO Doc 9303 Part 11 §9.2.1 berdasarkan `parameterId`.
  static ECDomainParameters domainParametersForId(
    int parameterId, {
    String? protocolLabel,
  }) {
    switch (parameterId) {
      case 8:
        return ECCurve_secp192r1();
      case 9:
        return ECCurve_brainpoolp192r1();
      case 10:
        return ECCurve_secp224r1();
      case 11:
        return ECCurve_brainpoolp224r1();
      case 12:
        return ECCurve_secp256r1();
      case 13:
        return ECCurve_brainpoolp256r1();
      case 14:
        return ECCurve_brainpoolp320r1();
      case 15:
        return ECCurve_secp384r1();
      case 16:
        return ECCurve_brainpoolp384r1();
      case 17:
        return ECCurve_brainpoolp512r1();
      case 18:
        return ECCurve_secp521r1();
      default:
        throw NfcPaceRequired(
          'Standardized PACE domain parameterId=$parameterId tidak didukung',
          protocol: protocolLabel ?? 'PACE parameterId=$parameterId',
        );
    }
  }

  /// Membangkitkan skalar kunci privat ECDH acak $d \in [1, n - 1]$ menggunakan [Random.secure].
  static BigInt generateRandomScalar(BigInt orderN) {
    final rng = Random.secure();
    final byteLen = (orderN.bitLength + 7) ~/ 8;
    while (true) {
      final bytes = Uint8List(byteLen);
      for (int i = 0; i < byteLen; i++) {
        bytes[i] = rng.nextInt(256);
      }
      final candidate = bytesToUnsignedBigInt(bytes) % orderN;
      if (candidate > BigInt.zero) {
        return candidate;
      }
    }
  }

  /// Mengodekan titik kurva eliptik ke format uncompressed X9.62 (`0x04 || X || Y`).
  static Uint8List encodeEcPoint(ECPoint point, ECDomainParameters params) {
    if (point.isInfinity) {
      throw const ValidationFailure('Titik EC infinity tidak dapat dikodekan');
    }
    final fieldByteLen = (params.curve.fieldSize + 7) ~/ 8;
    final xBytes = bigIntToFixedBytes(point.x!.toBigInteger()!, fieldByteLen);
    final yBytes = bigIntToFixedBytes(point.y!.toBigInteger()!, fieldByteLen);
    return Uint8List.fromList([0x04, ...xBytes, ...yBytes]);
  }

  /// Mendekode titik kurva eliptik uncompressed X9.62 (`0x04 || X || Y`) dan memvalidasinya di atas kurva.
  static ECPoint decodeEcPoint(Uint8List encoded, ECDomainParameters params) {
    final fieldByteLen = (params.curve.fieldSize + 7) ~/ 8;
    if (encoded.length != 1 + (2 * fieldByteLen) || encoded[0] != 0x04) {
      throw const NfcApduException(
        'Format titik kunci publik EC PACE tidak valid (wajib uncompressed 0x04 || X || Y)',
      );
    }
    final ECPoint? point;
    try {
      point = params.curve.decodePoint(encoded);
    } on Object catch (e) {
      throw NfcApduException('Gagal mendekode titik kurva eliptik PACE: $e');
    }
    if (point == null || point.isInfinity) {
      throw const NfcApduException('Titik kunci publik EC PACE bernilai infinity');
    }
    return point;
  }

  /// Menghitung generator baru Generic Mapping $\tilde{G} = (s \bmod n) \cdot G + H$,
  /// dengan $H = sk_{map,IFD} \cdot PK_{map,ICC}$.
  static ECDomainParameters computeGenericMappingDomain({
    required ECDomainParameters baseParams,
    required Uint8List nonceBytes,
    required BigInt mappingPrivateKey,
    required ECPoint peerMappingPublicKey,
  }) {
    final hPoint = peerMappingPublicKey * mappingPrivateKey;
    if (hPoint == null || hPoint.isInfinity) {
      throw const NfcApduException('Titik shared mapping H PACE bernilai infinity');
    }

    final sScalar = bytesToUnsignedBigInt(nonceBytes) % baseParams.n;
    final ECPoint? mappedG;
    if (sScalar == BigInt.zero) {
      mappedG = hPoint;
    } else {
      final sG = baseParams.G * sScalar;
      if (sG == null || sG.isInfinity) {
        mappedG = hPoint;
      } else {
        mappedG = sG + hPoint;
      }
    }

    if (mappedG == null || mappedG.isInfinity) {
      throw const NfcApduException('Generator hasil PACE Generic Mapping bernilai infinity');
    }

    return ECDomainParametersImpl(
      'pace-mapped',
      baseParams.curve,
      mappedG,
      baseParams.n,
      BigInt.one,
      baseParams.seed,
    );
  }

  /// Menghitung koordinat X rahasia bersama ECDH ($K = (sk \cdot PK_{peer}).x$) dengan panjang fixed field byte.
  static Uint8List computeEcdhSharedSecretX({
    required BigInt privateKey,
    required ECPoint peerPublicKey,
    required ECDomainParameters params,
  }) {
    final sharedPoint = peerPublicKey * privateKey;
    if (sharedPoint == null || sharedPoint.isInfinity) {
      throw const NfcApduException('Shared secret ECDH PACE bernilai infinity');
    }
    final fieldByteLen = (params.curve.fieldSize + 7) ~/ 8;
    return bigIntToFixedBytes(sharedPoint.x!.toBigInteger()!, fieldByteLen);
  }

  /// Membangun input DER `7F49 { 06(OID), 86(PK_uncompressed) }` untuk token autentikasi mutual PACE.
  static Uint8List buildAuthTokenInput({
    required Uint8List rawOidBytes,
    required Uint8List uncompressedPublicKeyBytes,
  }) {
    final oidTlv = _encodeSimpleTlv(0x06, rawOidBytes);
    final pkTlv = _encodeSimpleTlv(0x86, uncompressedPublicKeyBytes);
    final inner = Uint8List.fromList([...oidTlv, ...pkTlv]);
    return _encodeTwoByteTagTlv(0x7F, 0x49, inner);
  }

  /// Menghitung Authentication Token PACE (8-byte AES-CMAC atas `7F49 { 06(OID), 86(PK) }`).
  static Uint8List computeAuthToken({
    required Uint8List ksMac,
    required Uint8List rawOidBytes,
    required Uint8List uncompressedPublicKeyBytes,
  }) {
    final input = buildAuthTokenInput(
      rawOidBytes: rawOidBytes,
      uncompressedPublicKeyBytes: uncompressedPublicKeyBytes,
    );
    return aesCmac(ksMac, input, tagLength: 8);
  }

  static BigInt bytesToUnsignedBigInt(Uint8List bytes) {
    var result = BigInt.zero;
    for (final b in bytes) {
      result = (result << 8) | BigInt.from(b);
    }
    return result;
  }

  static Uint8List bigIntToFixedBytes(BigInt value, int length) {
    final out = Uint8List(length);
    var v = value;
    for (int i = length - 1; i >= 0; i--) {
      out[i] = (v & BigInt.from(0xFF)).toInt();
      v >>= 8;
    }
    return out;
  }

  static Uint8List _encodeSimpleTlv(int tag, Uint8List value) {
    final builder = BytesBuilder()..addByte(tag);
    _appendBerLength(builder, value.length);
    builder.add(value);
    return builder.toBytes();
  }

  static Uint8List _encodeTwoByteTagTlv(int tag1, int tag2, Uint8List value) {
    final builder = BytesBuilder()
      ..addByte(tag1)
      ..addByte(tag2);
    _appendBerLength(builder, value.length);
    builder.add(value);
    return builder.toBytes();
  }

  static void _appendBerLength(BytesBuilder builder, int length) {
    if (length < 0x80) {
      builder.addByte(length);
    } else if (length <= 0xFF) {
      builder.addByte(0x81);
      builder.addByte(length);
    } else {
      builder.addByte(0x82);
      builder.addByte((length >> 8) & 0xFF);
      builder.addByte(length & 0xFF);
    }
  }
}
