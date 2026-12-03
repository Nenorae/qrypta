// lib/src/features/authentication/data/nfc/passport_photo_storage_service.dart

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pointycastle/export.dart';
import 'package:qrypta/src/core/error/app_failure.dart';

/// Abstraksi penyimpanan kunci simetris AES-256 agar mudah diuji di level L1
/// tanpa bergantung pada platform channel Keystore/Keychain.
abstract class PassportPhotoKeyStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// Implementasi default [PassportPhotoKeyStore] berbasis [FlutterSecureStorage].
class SecureStoragePhotoKeyStore implements PassportPhotoKeyStore {
  final FlutterSecureStorage _storage;

  const SecureStoragePhotoKeyStore([FlutterSecureStorage? storage])
      : _storage = storage ?? const FlutterSecureStorage();

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// Penyimpanan foto wajah paspor (DG2) terenkripsi lokal menggunakan AES-256-GCM (K-1 / Golden Rule R9).
///
/// - Kunci simetris 256-bit dibangkitkan dengan [Random.secure] dan disimpan di
///   [FlutterSecureStorage] (`passport_photo_aes_key_v1`).
/// - Payload gambar terenkripsi disimpan di direktori privat aplikasi
///   (`vault/passport_profile.enc`) tanpa pernah meninggalkan file gambar polos di disk
///   maupun mengirimkan byte foto ke server/merchant.
class PassportPhotoStorageService {
  static const String aesKeyStorageKey = 'passport_photo_aes_key_v1';
  static const String vaultSubdir = 'vault';
  static const String vaultFileName = 'passport_profile.enc';
  static const int _aesKeyByteLength = 32;
  static const int _gcmNonceByteLength = 12;
  static const int _gcmTagBitLength = 128;
  static final List<int> _magicHeader = <int>[0x51, 0x50, 0x56, 0x31]; // 'QPV1'

  final PassportPhotoKeyStore _keyStore;
  final Future<Directory> Function() _baseDirectoryProvider;

  PassportPhotoStorageService({
    PassportPhotoKeyStore? keyStore,
    FlutterSecureStorage? secureStorage,
    Future<Directory> Function()? baseDirectoryProvider,
  })  : _keyStore = keyStore ?? SecureStoragePhotoKeyStore(secureStorage),
        _baseDirectoryProvider =
            baseDirectoryProvider ?? getApplicationDocumentsDirectory;

  Future<File> _resolveVaultFile() async {
    final baseDir = await _baseDirectoryProvider();
    return File('${baseDir.path}/$vaultSubdir/$vaultFileName');
  }

  /// Menyimpan [imageBytes] dalam bentuk terenkripsi AES-256-GCM ke penyimpanan lokal privat.
  Future<void> savePhoto(Uint8List imageBytes) async {
    if (imageBytes.isEmpty) {
      throw const ValidationFailure(
        'Foto wajah paspor kosong dan tidak dapat disimpan ke vault lokal.',
      );
    }

    try {
      final keyBytes = await _getOrCreateAesKey();
      final nonce = _generateSecureRandomBytes(_gcmNonceByteLength);

      final cipher = GCMBlockCipher(AESEngine())
        ..init(
          true,
          AEADParameters(
            KeyParameter(keyBytes),
            _gcmTagBitLength,
            nonce,
            Uint8List(0),
          ),
        );

      final cipherAndTag = cipher.process(imageBytes);

      final encoded = BytesBuilder(copy: false)
        ..add(_magicHeader)
        ..add(nonce)
        ..add(cipherAndTag);

      final file = await _resolveVaultFile();
      if (!await file.parent.exists()) {
        await file.parent.create(recursive: true);
      }
      await file.writeAsBytes(encoded.toBytes(), flush: true);
    } on AppFailure {
      rethrow;
    } on Object catch (e) {
      throw ValidationFailure(
        'Gagal menyimpan foto chip paspor terenkripsi lokal: $e',
      );
    }
  }

  /// Memuat dan mendekripsi foto paspor dari vault lokal ke RAM untuk dirender di UI.
  /// Mengembalikan `null` bila belum ada foto yang tersimpan.
  Future<Uint8List?> loadPhoto() async {
    File file;
    try {
      file = await _resolveVaultFile();
      if (!await file.exists()) {
        return null;
      }
    } on Object catch (e) {
      throw ValidationFailure(
        'Gagal mengakses lokasi vault foto paspor lokal: $e',
      );
    }

    Uint8List rawBytes;
    try {
      rawBytes = await file.readAsBytes();
    } on Object catch (e) {
      throw ValidationFailure(
        'Gagal membaca file vault foto paspor lokal: $e',
      );
    }

    final minLength =
        _magicHeader.length + _gcmNonceByteLength + (_gcmTagBitLength ~/ 8);
    if (rawBytes.length <= minLength) {
      throw const ValidationFailure(
        'File vault foto paspor lokal rusak atau terpotong.',
      );
    }

    for (int i = 0; i < _magicHeader.length; i++) {
      if (rawBytes[i] != _magicHeader[i]) {
        throw const ValidationFailure(
          'Header format vault foto paspor lokal tidak valid.',
        );
      }
    }

    final keyBytes = await _readExistingAesKey();
    if (keyBytes == null) {
      throw const ValidationFailure(
        'Kunci dekripsi foto paspor di SecureStorage tidak ditemukan.',
      );
    }

    final nonceStart = _magicHeader.length;
    final cipherStart = nonceStart + _gcmNonceByteLength;
    final nonce = Uint8List.sublistView(rawBytes, nonceStart, cipherStart);
    final cipherAndTag = Uint8List.sublistView(rawBytes, cipherStart);

    try {
      final cipher = GCMBlockCipher(AESEngine())
        ..init(
          false,
          AEADParameters(
            KeyParameter(keyBytes),
            _gcmTagBitLength,
            nonce,
            Uint8List(0),
          ),
        );

      return cipher.process(cipherAndTag);
    } on Object catch (e) {
      throw ValidationFailure(
        'Dekripsi AES-256-GCM foto paspor gagal (data termodifikasi atau kunci salah): $e',
      );
    }
  }

  /// Memeriksa apakah file vault terenkripsi dan kunci AES-nya tersedia.
  Future<bool> hasPhoto() async {
    try {
      final file = await _resolveVaultFile();
      if (!await file.exists()) return false;
      final key = await _readExistingAesKey();
      return key != null;
    } on Object catch (e) {
      throw ValidationFailure(
        'Gagal memeriksa status vault foto paspor lokal: $e',
      );
    }
  }

  /// Menghapus file vault foto paspor dan kunci enkripsinya saat kredensial dihapus.
  Future<void> deletePhoto() async {
    try {
      final file = await _resolveVaultFile();
      if (await file.exists()) {
        await file.delete();
      }
      await _keyStore.delete(aesKeyStorageKey);
    } on Object catch (e) {
      throw ValidationFailure(
        'Gagal menghapus vault foto paspor lokal: $e',
      );
    }
  }

  Future<Uint8List> _getOrCreateAesKey() async {
    final existing = await _readExistingAesKey();
    if (existing != null) return existing;

    final freshKey = _generateSecureRandomBytes(_aesKeyByteLength);
    await _keyStore.write(aesKeyStorageKey, base64Encode(freshKey));
    return freshKey;
  }

  Future<Uint8List?> _readExistingAesKey() async {
    final encoded = await _keyStore.read(aesKeyStorageKey);
    if (encoded == null || encoded.isEmpty) return null;

    final decoded = base64Decode(encoded);
    if (decoded.length != _aesKeyByteLength) {
      throw const ValidationFailure(
        'Panjang kunci AES-256 foto paspor di SecureStorage tidak valid.',
      );
    }
    return Uint8List.fromList(decoded);
  }

  static Uint8List _generateSecureRandomBytes(int length) {
    final rng = Random.secure();
    final out = Uint8List(length);
    for (int i = 0; i < length; i++) {
      out[i] = rng.nextInt(256);
    }
    return out;
  }
}
