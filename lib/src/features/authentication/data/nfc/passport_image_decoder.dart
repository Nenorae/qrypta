// lib/src/features/authentication/data/nfc/passport_image_decoder.dart

import 'dart:ui' as ui;
import 'package:flutter/services.dart';
import 'package:qrypta/src/core/error/app_failure.dart';
import 'package:qrypta/src/features/authentication/data/nfc/dg2_parser.dart';

/// Kontrak platform decoder untuk mengonversi gambar JPEG 2000 (.jp2/.j2k) ke PNG siap render Flutter.
abstract class Jpeg2000PlatformDecoder {
  Future<Uint8List> decodeToPng(Uint8List jp2Bytes);
}

/// Implementasi default via MethodChannel Android native (OpenJPEG / JP2ForAndroid).
class MethodChannelJpeg2000Decoder implements Jpeg2000PlatformDecoder {
  static const String channelName = 'com.example.qrypta/passport_image';
  static const MethodChannel _channel = MethodChannel(channelName);

  const MethodChannelJpeg2000Decoder();

  @override
  Future<Uint8List> decodeToPng(Uint8List jp2Bytes) async {
    if (jp2Bytes.isEmpty) {
      throw const ValidationFailure('Byte JPEG 2000 kosong');
    }
    try {
      final result = await _channel.invokeMethod<Uint8List>(
        'decodeJpeg2000ToPng',
        <String, dynamic>{'bytes': jp2Bytes},
      );
      if (result == null || result.isEmpty) {
        throw const ValidationFailure('Decoder native mengembalikan byte gambar kosong');
      }
      return result;
    } on MissingPluginException {
      throw const ValidationFailure(
        'Decoder JPEG 2000 native tidak tersedia pada platform/lingkungan eksekusi ini',
      );
    } on PlatformException catch (e) {
      throw ValidationFailure(
        'Gagal mendekode JPEG 2000 native: ${e.message ?? e.code}',
      );
    }
  }
}

/// Hasil dekoding gambar wajah e-Passport menjadi byte yang siap dirender di Flutter (`Image.memory`).
class DecodedPassportPhoto {
  final Uint8List? displayableBytes;
  final PassportFaceImageFormat sourceFormat;
  final int? width;
  final int? height;
  final bool decodeSupported;
  final String? decodeError;

  const DecodedPassportPhoto({
    required this.displayableBytes,
    required this.sourceFormat,
    this.width,
    this.height,
    required this.decodeSupported,
    this.decodeError,
  });

  bool get isReadyToDisplay =>
      decodeSupported && displayableBytes != null && displayableBytes!.isNotEmpty;
}

/// Fungsi probe codec gambar (default menggunakan `dart:ui` Skia/Impeller).
typedef ImageCodecProbe = Future<({int width, int height})> Function(Uint8List bytes);

/// Decoder gambar wajah e-Passport lintas format:
/// - JPEG: divalidasi integritasnya melalui `ui.instantiateImageCodec`
/// - JPEG 2000 (JP2 / J2K): didekode ke PNG via OpenJPEG native Android (`Jpeg2000PlatformDecoder`)
class PassportImageDecoder {
  final Jpeg2000PlatformDecoder _jp2Decoder;
  final ImageCodecProbe _codecProbe;

  PassportImageDecoder({
    Jpeg2000PlatformDecoder? jp2Decoder,
    ImageCodecProbe? codecProbe,
  })  : _jp2Decoder = jp2Decoder ?? const MethodChannelJpeg2000Decoder(),
        _codecProbe = codecProbe ?? _defaultDartUiCodecProbe;

  /// Memvalidasi dan mengonversi [parsedDg2] menjadi [DecodedPassportPhoto] siap tampil.
  /// Tidak pernah menghasilkan gambar placeholder palsu bila dekoding gagal.
  Future<DecodedPassportPhoto> decode(ParsedDg2 parsedDg2) async {
    if (parsedDg2.rawImageBytes.isEmpty ||
        parsedDg2.imageFormat == PassportFaceImageFormat.unknown) {
      return DecodedPassportPhoto(
        displayableBytes: null,
        sourceFormat: parsedDg2.imageFormat,
        width: parsedDg2.width,
        height: parsedDg2.height,
        decodeSupported: false,
        decodeError: 'Format gambar biometrik EF.DG2 tidak didukung atau kosong',
      );
    }

    if (parsedDg2.imageFormat == PassportFaceImageFormat.jpeg) {
      try {
        final dims = await _codecProbe(parsedDg2.rawImageBytes);
        return DecodedPassportPhoto(
          displayableBytes: parsedDg2.rawImageBytes,
          sourceFormat: PassportFaceImageFormat.jpeg,
          width: dims.width > 0 ? dims.width : parsedDg2.width,
          height: dims.height > 0 ? dims.height : parsedDg2.height,
          decodeSupported: true,
        );
      } on Object catch (e) {
        return DecodedPassportPhoto(
          displayableBytes: null,
          sourceFormat: PassportFaceImageFormat.jpeg,
          width: parsedDg2.width,
          height: parsedDg2.height,
          decodeSupported: false,
          decodeError: 'Data JPEG EF.DG2 korup atau tidak dapat didekode: $e',
        );
      }
    }

    // Format JPEG 2000 (JP2 container / J2K codestream)
    try {
      final pngBytes = await _jp2Decoder.decodeToPng(parsedDg2.rawImageBytes);
      final dims = await _codecProbe(pngBytes);
      return DecodedPassportPhoto(
        displayableBytes: pngBytes,
        sourceFormat: parsedDg2.imageFormat,
        width: dims.width > 0 ? dims.width : parsedDg2.width,
        height: dims.height > 0 ? dims.height : parsedDg2.height,
        decodeSupported: true,
      );
    } on Object catch (e) {
      final msg = e is AppFailure ? e.message : e.toString();
      return DecodedPassportPhoto(
        displayableBytes: null,
        sourceFormat: parsedDg2.imageFormat,
        width: parsedDg2.width,
        height: parsedDg2.height,
        decodeSupported: false,
        decodeError: msg,
      );
    }
  }

  static Future<({int width, int height})> _defaultDartUiCodecProbe(Uint8List bytes) async {
    final codec = await ui.instantiateImageCodec(bytes);
    try {
      final frame = await codec.getNextFrame();
      try {
        return (width: frame.image.width, height: frame.image.height);
      } finally {
        frame.image.dispose();
      }
    } finally {
      codec.dispose();
    }
  }
}
