// test/qa_telemetry_test.dart

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:qrypta/src/core/utils/qa_telemetry.dart';

void main() {
  tearDown(() {
    QaTelemetry.debugOverrideEnabled = null;
    QaTelemetry.debugLogSink = null;
  });

  group('QaTelemetry (Tahap 2 Jalur B & Golden Rule R9)', () {
    test('default compilation flag QA_TELEMETRY=false tidak mencetak event', () {
      final emitted = <String>[];
      QaTelemetry.debugLogSink = emitted.add;
      QaTelemetry.debugOverrideEnabled = false;

      qaLog('nfc_dg2_read', 'ok', ms: 420, meta: {'bytes': 12345});

      expect(emitted, isEmpty);
    });

    test('mencetak payload JSON [QA_EVENT] terstruktur saat diaktifkan', () {
      final emitted = <String>[];
      QaTelemetry.debugLogSink = emitted.add;
      QaTelemetry.debugOverrideEnabled = true;

      qaLog(
        'nfc_dg2_decode',
        'ok',
        ms: 315,
        meta: {
          'format': 'jp2',
          'width': 480,
          'height': 600,
          'bytes': 22410,
          'dg2Match': true,
        },
      );

      expect(emitted, hasLength(1));
      expect(emitted.first, startsWith('[QA_EVENT] '));
      final jsonStr = emitted.first.substring('[QA_EVENT] '.length);
      final parsed = jsonDecode(jsonStr) as Map<String, dynamic>;

      expect(parsed['stage'], 'nfc_dg2_decode');
      expect(parsed['status'], 'ok');
      expect(parsed['ms'], 315);
      expect(parsed['ts'], isNotEmpty);
      expect(parsed['meta']['format'], 'jp2');
      expect(parsed['meta']['bytes'], 22410);
      expect(parsed['meta']['dg2Match'], isTrue);
    });

    test('menegakkan Zero-PII R9: menyensor MRZ, paspor, nama, DG2, PIN, & privateKey', () {
      final emitted = <String>[];
      QaTelemetry.debugLogSink = emitted.add;
      QaTelemetry.debugOverrideEnabled = true;

      qaLog(
        'btid_issue',
        'ok',
        meta: {
          'mrz': 'P<IDNWANDERER<<ALICE<<<<<<<<<<<<<<<<<<<<<<<<',
          'passportNumber': 'C9988776',
          'fullName': 'ALICE WANDERER',
          'rawDg2': Uint8List.fromList([1, 2, 3, 4]),
          'privateKey': '0xaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
          'pin': '987654',
          'bytes': 18400,
          'wallet': '0x1234567890abcdef1234567890abcdef12345678',
          'nested': {
            'line1': 'P<IDNDOE<<JOHN<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<',
            'okCount': 2,
          },
        },
      );

      expect(emitted, hasLength(1));
      final line = emitted.first;
      expect(line, isNot(contains('C9988776')));
      expect(line, isNot(contains('ALICE WANDERER')));
      expect(line, isNot(contains('P<IDN')));
      expect(line, isNot(contains('987654')));
      expect(line, isNot(contains('0xaaaa')));

      final parsed = jsonDecode(line.substring('[QA_EVENT] '.length)) as Map<String, dynamic>;
      expect(parsed['meta']['mrz'], '[REDACTED_PII]');
      expect(parsed['meta']['passportNumber'], '[REDACTED_PII]');
      expect(parsed['meta']['fullName'], '[REDACTED_PII]');
      expect(parsed['meta']['rawDg2'], '[REDACTED_PII]');
      expect(parsed['meta']['privateKey'], '[REDACTED_PII]');
      expect(parsed['meta']['pin'], '[REDACTED_PII]');
      expect(parsed['meta']['nested']['line1'], '[REDACTED_PII]');
      expect(parsed['meta']['nested']['okCount'], 2);
      expect(parsed['meta']['bytes'], 18400);
      expect(parsed['meta']['wallet'], '0x1234567890abcdef1234567890abcdef12345678');
    });

    test('logError menyensor pola MRZ/private key dalam teks exception', () {
      final emitted = <String>[];
      QaTelemetry.debugLogSink = emitted.add;
      QaTelemetry.debugOverrideEnabled = true;

      QaTelemetry.logError(
        'nfc_session',
        Exception('Parse failed near P<IDNDUMMY<<PERSON<<<<<<<<<<<<<<<<<<<<<<'),
        meta: {'bytes': 4096},
      );

      expect(emitted, hasLength(1));
      final line = emitted.first;
      expect(line, isNot(contains('P<IDN')));
      expect(line, contains('[REDACTED_MRZ]'));
      final parsed = jsonDecode(line.substring('[QA_EVENT] '.length)) as Map<String, dynamic>;
      expect(parsed['stage'], 'nfc_session');
      expect(parsed['status'], 'error');
      expect(parsed['meta']['bytes'], 4096);
    });
  });
}
