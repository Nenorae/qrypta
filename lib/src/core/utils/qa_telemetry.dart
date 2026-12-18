// lib/src/core/utils/qa_telemetry.dart

import 'dart:convert';
import 'package:flutter/foundation.dart';

const bool _qaTelemetryFlag = bool.fromEnvironment(
  'QA_TELEMETRY',
  defaultValue: false,
);

/// Helper telemetri terstruktur ringan untuk audit perangkat fisik (`E1`–`E24` + `E3b`/`E18e`).
///
/// Menegakkan Golden Rule R9 (Zero-PII):
/// - Aktif HANYA bila `--dart-define=QA_TELEMETRY=true` (atau override test).
/// - Menggunakan `print('[QA_EVENT] ...')` agar tembus ke `adb logcat` pada build `--release`.
/// - Secara aktif menyaring kunci/nilai sensitif (MRZ, nomor paspor, nama lengkap, DG2, PIN, privateKey).
class QaTelemetry {
  const QaTelemetry._();

  @visibleForTesting
  static bool? debugOverrideEnabled;

  @visibleForTesting
  static void Function(String line)? debugLogSink;

  static bool get isEnabled => debugOverrideEnabled ?? _qaTelemetryFlag;

  static const Set<String> _forbiddenKeys = <String>{
    'mrz',
    'rawmrz',
    'mrztext',
    'mrzline1',
    'mrzline2',
    'line1',
    'line2',
    'rawline1',
    'rawline2',
    'passport',
    'passportnumber',
    'passportmasked',
    'docnumber',
    'documentnumber',
    'fullname',
    'name',
    'surname',
    'givenname',
    'givennames',
    'dob',
    'birthdate',
    'dg1',
    'rawdg1',
    'dg2',
    'rawdg2',
    'facephoto',
    'faceimagebytes',
    'rawfaceimagebytes',
    'displayablefaceimagebytes',
    'photobytes',
    'imagebytes',
    'privatekey',
    'mnemonic',
    'seed',
    'pin',
    'password',
    'secret',
    'apikey',
    'apisecret',
    'devicetoken',
    'authorization',
  };

  static final RegExp _mrzLinePattern = RegExp(
    r'P<[A-Z0-9<]{10,}|[A-Z0-9<]{16,}<<[A-Z0-9<]{4,}',
  );
  static final RegExp _pemPrivKeyPattern = RegExp(
    r'-----BEGIN ([A-Z0-9 ]+ )?PRIVATE KEY-----[\s\S]*?-----END ([A-Z0-9 ]+ )?PRIVATE KEY-----',
  );

  /// Mencatat event QA terstruktur ke logcat dengan sanitasi R9.
  static void log(
    String stage,
    String status, {
    int? ms,
    Map<String, dynamic>? meta,
  }) {
    if (!isEnabled) return;

    final sanitizedMeta = meta == null ? null : sanitizeMeta(meta);
    final payload = <String, dynamic>{
      'ts': DateTime.now().toUtc().toIso8601String(),
      'stage': stage,
      'status': status,
      if (ms != null) 'ms': ms,
      if (sanitizedMeta != null && sanitizedMeta.isNotEmpty)
        'meta': sanitizedMeta,
    };

    final line = '[QA_EVENT] ${jsonEncode(payload)}';
    final sink = debugLogSink;
    if (sink != null) {
      sink(line);
      return;
    }
    // ignore: avoid_print
    print(line);
  }

  /// Mencatat error/exception global atau tahap kritis tanpa membocorkan PII.
  static void logError(
    String stage,
    Object error, {
    StackTrace? stack,
    Map<String, dynamic>? meta,
  }) {
    if (!isEnabled) return;

    final mergedMeta = <String, dynamic>{
      'errorType': error.runtimeType.toString(),
      'message': sanitizeText(error.toString(), maxLength: 220),
      if (stack != null) 'stackTop': _extractTopFrames(stack),
      if (meta != null) ...meta,
    };
    log(stage, 'error', meta: mergedMeta);
  }

  /// Membersihkan map metadata dari key/value PII sesuai Golden Rule R9.
  static Map<String, dynamic> sanitizeMeta(Map<String, dynamic> input) {
    final clean = <String, dynamic>{};
    for (final entry in input.entries) {
      final normalizedKey = entry.key.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '').toLowerCase();
      if (_forbiddenKeys.contains(normalizedKey)) {
        clean[entry.key] = '[REDACTED_PII]';
        continue;
      }
      clean[entry.key] = _sanitizeValue(entry.value);
    }
    return clean;
  }

  static dynamic _sanitizeValue(dynamic value) {
    if (value == null || value is num || value is bool) {
      return value;
    }
    if (value is Uint8List) {
      return '<bytes:${value.length}>';
    }
    if (value is String) {
      return sanitizeText(value, maxLength: 220);
    }
    if (value is Map) {
      final mapped = <String, dynamic>{};
      for (final entry in value.entries) {
        mapped[entry.key.toString()] = entry.value;
      }
      return sanitizeMeta(mapped);
    }
    if (value is Iterable) {
      return value.take(20).map(_sanitizeValue).toList();
    }
    return sanitizeText(value.toString(), maxLength: 220);
  }

  static String sanitizeText(String raw, {int maxLength = 220}) {
    var out = raw.replaceAll(_pemPrivKeyPattern, '[REDACTED_PRIVATE_KEY]');
    out = out.replaceAll(_mrzLinePattern, '[REDACTED_MRZ]');
    out = out.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (out.length > maxLength) {
      out = '${out.substring(0, maxLength)}...';
    }
    return out;
  }

  static String _extractTopFrames(StackTrace stack) {
    final lines = stack
        .toString()
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .take(3)
        .toList();
    return sanitizeText(lines.join(' | '), maxLength: 240);
  }
}

/// Alias fungsi ringkas sesuai spesifikasi master plan Tahap 2 Jalur B.
void qaLog(
  String stage,
  String status, {
  int? ms,
  Map<String, dynamic>? meta,
}) {
  QaTelemetry.log(stage, status, ms: ms, meta: meta);
}
