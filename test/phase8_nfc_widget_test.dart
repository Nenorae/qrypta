// test/phase8_nfc_widget_test.dart

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' as http_testing;
import 'package:nfc_manager/nfc_manager.dart';
import 'package:qrypta/src/core/data/models/audit_transaction_model.dart';
import 'package:qrypta/src/core/data/models/btid_credential_model.dart';
import 'package:qrypta/src/core/data/models/immigration_data.dart';
import 'package:qrypta/src/core/data/models/token_model.dart';
import 'package:qrypta/src/core/error/app_failure.dart';
import 'package:qrypta/src/core/outbox/outbox_repository.dart';
import 'package:qrypta/src/core/services/blockchain/audit_storage_service.dart';
import 'package:qrypta/src/core/services/blockchain/blockchain_service.dart';
import 'package:qrypta/src/core/services/blockchain/verification_transaction_service.dart';
import 'package:qrypta/src/core/services/identity/btid_issuance_service.dart';
import 'package:qrypta/src/core/utils/mrz_parser.dart';
import 'package:qrypta/src/features/authentication/data/nfc/dg2_parser.dart';
import 'package:qrypta/src/features/authentication/data/nfc/nfc_passport_service.dart';
import 'package:qrypta/src/features/authentication/data/nfc/passport_photo_storage_service.dart';
import 'package:qrypta/src/features/authentication/domain/models/nfc_passport_models.dart';
import 'package:qrypta/src/features/authentication/domain/repositories/authentication_repository.dart';
import 'package:qrypta/src/features/authentication/presentation/providers/auth_providers.dart';
import 'package:qrypta/src/features/authentication/presentation/providers/btid_provider.dart';
import 'package:qrypta/src/features/authentication/presentation/screens/btid_issued_screen.dart';
import 'package:qrypta/src/features/authentication/presentation/screens/passport_verification_flow_screen.dart';
import 'package:qrypta/src/features/home/presentation/tabs/tab_home.dart';
import 'package:qrypta/src/features/home/presentation/tabs/tab_id.dart';
import 'package:qrypta/src/features/home/presentation/tabs/tab_profile.dart';
import 'package:qrypta/src/features/tokens/presentation/providers/token_provider.dart';
import 'package:qrypta/src/features/verification/logic/verification_controller.dart';
import 'package:qrypta/src/features/verification/presentation/widgets/btid_card_widget.dart';
import 'fixtures/nfc_fixtures.dart';

class MockNfcPassportService extends NfcPassportService {
  final NfcAvailability mockAvailability;
  final PassportChipData? mockSuccessData;
  final AppFailure? mockFailure;

  MockNfcPassportService({
    this.mockAvailability = NfcAvailability.enabled,
    this.mockSuccessData,
    this.mockFailure,
  });

  @override
  Future<NfcAvailability> checkHardwareAvailability() async {
    return mockAvailability;
  }

  @override
  Future<void> startPhysicalScanningSession({
    required MrzParseResult cameraMrz,
    required NfcProgressCallback onProgress,
    required void Function(PassportChipData data) onSuccess,
    required void Function(AppFailure failure) onError,
  }) async {
    onProgress(NfcReadStage.waitingForPassport, 'Hold passport firmly against phone back antenna');
    if (mockFailure != null) {
      onError(mockFailure!);
    } else if (mockSuccessData != null) {
      onProgress(NfcReadStage.establishingSecureChannel, 'Establishing secure channel (BAC/PACE)...');
      onProgress(NfcReadStage.readingDg1, 'Reading passport data (DG1: MRZ)...');
      onProgress(NfcReadStage.readingEfSod, 'Reading signed security data (SOD)...');
      onSuccess(mockSuccessData!);
    }
  }

  @override
  Future<void> cancelScanningSession() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MrzParseResult testMrz;

  setUp(() {
    testMrz = MrzParser.parse(
      NfcTestFixtures.utopiaMrzLine1,
      NfcTestFixtures.utopiaMrzLine2,
    );
  });

  Widget createWidgetUnderTest(NfcPassportService service) {
    return MaterialApp(
      home: PassportVerificationFlowScreen(
        mrzResult: testMrz,
        nfcService: service,
      ),
    );
  }

  group('Phase 8.1 & 8.2: PassportVerificationFlowScreen Real UI Tests (Level L1)', () {
    testWidgets('L1: Displays disabled NFC warning banner when phone NFC is turned off', (tester) async {
      final mockService = MockNfcPassportService(
        mockAvailability: NfcAvailability.disabled,
      );

      await tester.pumpWidget(createWidgetUnderTest(mockService));
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('NFC is disabled. Please turn on NFC in phone settings.'), findsOneWidget);
      expect(find.text('Try Scanning Again'), findsOneWidget);
    });

    testWidgets('L1: Displays unsupported hardware message when phone lacks NFC chip', (tester) async {
      final mockService = MockNfcPassportService(
        mockAvailability: NfcAvailability.unsupported,
      );

      await tester.pumpWidget(createWidgetUnderTest(mockService));
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('This device does not have an NFC chip reader.'), findsOneWidget);
    });

    testWidgets('L1: Displays tag lost error message when passport is moved mid-read', (tester) async {
      final mockService = MockNfcPassportService(
        mockAvailability: NfcAvailability.enabled,
        mockFailure: const NfcTagLost('Passport tag was moved too quickly from antenna'),
      );

      await tester.pumpWidget(createWidgetUnderTest(mockService));
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Passport tag was moved too quickly from antenna'), findsOneWidget);
      expect(find.text('Try Scanning Again'), findsOneWidget);
    });

    testWidgets('L1: Successfully advances to PKI Auth view and displays dynamic PassiveAuth attributes', (tester) async {
      final dg1 = NfcTestFixtures.createDg1Binary();
      final sod = NfcTestFixtures.createSodBinary(dg1Bytes: dg1, countryCode: 'UTO');

      final chipData = PassportChipData(
        ldsVersion: '1.7',
        dataGroupsPresent: [1, 2, 14],
        rawDg1: dg1,
        rawEfSod: sod,
        chipMrz: testMrz,
        passiveAuth: const PassiveAuthResult(
          isValid: true,
          status: PassiveAuthStatus.genuine,
          reasons: ['All DG hashes match SOD', 'Signature valid', 'CSCA verified'],
          issuingCountry: 'UTO',
          dscSubject: 'C=UTO, CN=Utopia Document Signer 2026',
          dscIssuer: 'C=UTO, CN=Utopia CSCA Root',
          dscSerial: 'A1B2C3D4',
          hashAlgorithm: 'SHA-256',
          signatureAlgorithm: 'RSA-SHA256',
          dgHashesMatched: {1: true},
          cscaCountry: 'Utopia (ICAO Specimen Authority)',
        ),
        readDurationMs: 850,
      );

      final mockService = MockNfcPassportService(
        mockAvailability: NfcAvailability.enabled,
        mockSuccessData: chipData,
      );

      await tester.pumpWidget(createWidgetUnderTest(mockService));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 700));

      // Memastikan berpindah ke step 2 (Passive Authentication)
      expect(find.text('Passive Authentication (ICAO Doc 9303)'), findsOneWidget);
      expect(find.textContaining('DG1 hash matched SOD (SHA-256)'), findsOneWidget);
      expect(find.textContaining('Utopia (ICAO Specimen Authority) Master List CSCA verified'), findsOneWidget);

      // Buka modal Security Details
      final detailsBtn = find.text('Security details');
      expect(detailsBtn, findsOneWidget);
      await tester.tap(detailsBtn);
      await tester.pump(const Duration(milliseconds: 300));

      // Verifikasi bahwa modal menampilkan nilai PKI dinamis, BUKAN string hardcoded
      expect(find.text('PKI Security Details'), findsOneWidget);
      expect(find.text('C=UTO, CN=Utopia Document Signer 2026'), findsOneWidget);
      expect(find.text('A1B2C3D4'), findsOneWidget);
      expect(find.text('VALIDATED · GENUINE'), findsOneWidget);
    });

    testWidgets('L1: Displays UNVERIFIED badge in trust chain when country root CSCA is missing from store', (tester) async {
      final dg1 = NfcTestFixtures.createDg1Binary();
      final sod = NfcTestFixtures.createSodBinary(dg1Bytes: dg1, countryCode: 'XYZ');

      final chipData = PassportChipData(
        ldsVersion: '1.7',
        dataGroupsPresent: [1],
        rawDg1: dg1,
        rawEfSod: sod,
        chipMrz: testMrz,
        passiveAuth: const PassiveAuthResult(
          isValid: true,
          status: PassiveAuthStatus.unverifiedNoTrustAnchor,
          reasons: ['Root CSCA for XYZ not in local trust store'],
          issuingCountry: 'XYZ',
          dscSubject: 'C=XYZ, CN=Document Signer',
          dscIssuer: 'C=XYZ, CN=CSCA Root',
          dscSerial: 'FF0011',
          hashAlgorithm: 'SHA-256',
          signatureAlgorithm: 'RSA-SHA256',
          dgHashesMatched: {1: true},
          cscaCountry: null,
        ),
        readDurationMs: 900,
      );

      final mockService = MockNfcPassportService(
        mockAvailability: NfcAvailability.enabled,
        mockSuccessData: chipData,
      );

      await tester.pumpWidget(createWidgetUnderTest(mockService));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 700));

      // Verifikasi bahwa label unverified ditampilkan secara jujur
      expect(find.textContaining('Root CSCA for ${testMrz.nationality} unverified in local trust store'), findsOneWidget);

      // Buka modal
      await tester.tap(find.text('Security details'));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('UNVERIFIED · NO TRUST ANCHOR'), findsOneWidget);
    });
  });

  group('Fase 4: DG2 Chip Photo UI, Security Modal, Profile Integration & Sanitization (Level L1)', () {
    testWidgets('L1: PassiveAuthStepView displays DG2 face Image, metadata, and DG1/DG2 hash badges', (tester) async {
      final dg1 = NfcTestFixtures.createDg1Binary();
      final dg2 = NfcTestFixtures.createSyntheticDg2Binary(imagePayloadSize: 2048);
      final sod = NfcTestFixtures.createSodBinary(dg1Bytes: dg1, dg2Bytes: dg2, countryCode: 'UTO');

      final chipData = PassportChipData(
        ldsVersion: '0107',
        dataGroupsPresent: [1, 2, 14],
        rawDg1: dg1,
        rawDg2: dg2,
        rawEfSod: sod,
        chipMrz: testMrz,
        passiveAuth: const PassiveAuthResult(
          isValid: true,
          status: PassiveAuthStatus.genuine,
          reasons: ['DG1 & DG2 matched SOD', 'DSC validated', 'CSCA verified'],
          issuingCountry: 'UTO',
          dscSubject: 'C=UTO, CN=Utopia DS',
          dscIssuer: 'C=UTO, CN=Utopia CSCA',
          dscSerial: 'AA11BB22',
          hashAlgorithm: 'SHA-256',
          signatureAlgorithm: 'ECDSA-SHA256',
          dgHashesMatched: {1: true, 2: true},
          cscaCountry: 'Utopia (ICAO Specimen)',
        ),
        readDurationMs: 1240,
        rawFaceImageBytes: NfcTestFixtures.validSyntheticJpegBytes,
        displayableFaceImageBytes: NfcTestFixtures.validSyntheticJpegBytes,
        faceImageFormat: PassportFaceImageFormat.jpeg,
        faceWidth: 16,
        faceHeight: 16,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            backgroundColor: const Color(0xFF0A0F1D),
            body: PassiveAuthStepView(
              passiveAuthResult: chipData.passiveAuth,
              chipData: chipData,
              mrzResult: testMrz,
              onShowSecurityDetails: () {
                PkiSecurityModal.show(
                  context: tester.element(find.byType(PassiveAuthStepView)),
                  passiveAuthResult: chipData.passiveAuth,
                  mrzResult: testMrz,
                  chipData: chipData,
                );
              },
              onContinueToLiveness: () {},
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(const Key('passport_chip_verification_proof_card')), findsOneWidget);
      expect(find.byType(Image), findsOneWidget);
      expect(find.text('16×16 px'), findsOneWidget);
      expect(find.text('DG1 Hash ✅'), findsOneWidget);
      expect(find.text('DG2 Hash ✅'), findsOneWidget);
      expect(find.text('DG1 & DG2 hashes matched SOD (SHA-256)'), findsOneWidget);

      // Buka PkiSecurityModal & verifikasi baris DG2 tanpa overflow
      await tester.tap(find.text('Security details'));
      await tester.pumpAndSettle();

      expect(find.text('LDS Version'), findsOneWidget);
      expect(find.text('0107'), findsOneWidget);
      expect(find.text('Data Groups Present'), findsOneWidget);
      expect(find.text('DG1, DG2, DG14'), findsOneWidget);
      expect(find.text('DG1 Hash Status'), findsOneWidget);
      expect(find.text('DG2 Hash Status'), findsOneWidget);
      expect(find.text('Matched'), findsNWidgets(2));
      expect(find.text('DG2 Format & Size'), findsOneWidget);
      expect(find.text('Read Duration'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(PkiSecurityModal),
          matching: find.text('1240 ms'),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('L1: PkiSecurityModal displays honest N/A (EF.COM skipped) and read DGs when efComParsed is false', (tester) async {
      final dg1 = NfcTestFixtures.createDg1Binary();
      final dg2 = NfcTestFixtures.createSyntheticDg2Binary(imagePayloadSize: 512);
      final sod = NfcTestFixtures.createSodBinary(dg1Bytes: dg1, dg2Bytes: dg2, countryCode: 'IDN');

      final chipData = PassportChipData(
        ldsVersion: 'N/A',
        dataGroupsPresent: [1, 2],
        efComParsed: false,
        rawDg1: dg1,
        rawDg2: dg2,
        rawEfSod: sod,
        chipMrz: testMrz,
        passiveAuth: const PassiveAuthResult(
          isValid: true,
          status: PassiveAuthStatus.unverifiedNoTrustAnchor,
          reasons: ['Root CSCA for IDN not in local trust store'],
          issuingCountry: 'IDN',
          dscSubject: 'C=ID, CN=DS01',
          dscIssuer: 'C=ID, CN=CSCA01',
          dscSerial: '998877',
          hashAlgorithm: 'SHA-256',
          signatureAlgorithm: 'RSA-SHA256',
          dgHashesMatched: {1: true, 2: true},
        ),
        readDurationMs: 750,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            backgroundColor: const Color(0xFF0A0F1D),
            body: PkiSecurityModal(
              passiveAuthResult: chipData.passiveAuth,
              mrzResult: testMrz,
              chipData: chipData,
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('LDS Version'), findsOneWidget);
      expect(find.text('N/A (EF.COM skipped)'), findsOneWidget);
      expect(find.text('Data Groups Present'), findsOneWidget);
      expect(find.text('DG1, DG2'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('L1: PassiveAuthStepView displays honest diagnostic card on faceDecodeError & UNVERIFIED_NO_TRUST_ANCHOR', (tester) async {
      final dg1 = NfcTestFixtures.createDg1Binary();
      final dg2 = NfcTestFixtures.createSyntheticDg2Binary(
        format: PassportFaceImageFormat.jpeg2000Jp2,
      );
      final sod = NfcTestFixtures.createSodBinary(dg1Bytes: dg1, dg2Bytes: dg2, countryCode: 'IDN');

      final chipData = PassportChipData(
        ldsVersion: '0107',
        dataGroupsPresent: [1, 2],
        rawDg1: dg1,
        rawDg2: dg2,
        rawEfSod: sod,
        chipMrz: testMrz,
        passiveAuth: const PassiveAuthResult(
          isValid: true,
          status: PassiveAuthStatus.unverifiedNoTrustAnchor,
          reasons: ['Root CSCA for IDN not in local trust store'],
          issuingCountry: 'IDN',
          dscSubject: 'C=ID, CN=DS01',
          dscIssuer: 'C=ID, CN=CSCA01',
          dscSerial: '998877',
          hashAlgorithm: 'SHA-256',
          signatureAlgorithm: 'RSA-SHA256',
          dgHashesMatched: {1: true, 2: true},
        ),
        readDurationMs: 980,
        faceImageFormat: PassportFaceImageFormat.jpeg2000Jp2,
        faceDecodeError: 'Native JP2 decoder unavailable in headless test',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            backgroundColor: const Color(0xFF0A0F1D),
            body: PassiveAuthStepView(
              passiveAuthResult: chipData.passiveAuth,
              chipData: chipData,
              mrzResult: testMrz,
              onShowSecurityDetails: () {},
              onContinueToLiveness: () {},
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(Image), findsNothing);
      expect(find.byIcon(Icons.person_rounded), findsNothing);
      expect(find.byKey(const Key('dg2_decode_diagnostic_banner')), findsOneWidget);
      expect(find.text('Decode Error'), findsOneWidget);
      expect(find.text('UNVERIFIED_NO_TRUST_ANCHOR'), findsOneWidget);
      expect(find.text('DG1 Hash ✅'), findsOneWidget);
      expect(find.text('DG2 Hash ✅'), findsOneWidget);
    });

    testWidgets('L1: NfcStepView displays DG2 transfer badge and NfcPaceRequired diagnostic card', (tester) async {
      final anim = const AlwaysStoppedAnimation<double>(0.5);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            backgroundColor: const Color(0xFF0A0F1D),
            body: NfcStepView(
              pulseAnimation: anim,
              nfcErrorMessage: null,
              nfcStageMessage: 'Reading passport portrait photo (DG2): 14.2 / 22.8 KB...',
              nfcProgress: 0.72,
              isNfcScanning: true,
              nfcStage: NfcReadStage.readingDg2,
              onRetry: () {},
            ),
          ),
        ),
      );

      expect(find.text('EF.DG2 · Portrait Photo Transfer'), findsOneWidget);
      expect(
        find.text('Reading passport portrait photo (DG2): 14.2 / 22.8 KB...'),
        findsOneWidget,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            backgroundColor: const Color(0xFF0A0F1D),
            body: NfcStepView(
              pulseAnimation: anim,
              nfcErrorMessage: 'Chip mewajibkan kanal PACE',
              nfcStageMessage: 'Error',
              nfcProgress: 0.0,
              isNfcScanning: false,
              nfcStage: NfcReadStage.error,
              nfcFailure: const NfcPaceRequired(
                'Chip mewajibkan kanal PACE',
                protocol: 'PACE-ECDH-GM-AES-CBC-CMAC-128',
              ),
              onRetry: () {},
            ),
          ),
        ),
      );

      expect(find.text('PACE / SAC Protocol Required'), findsOneWidget);
      expect(find.textContaining('PACE-ECDH-GM-AES-CBC-CMAC-128'), findsOneWidget);
    });

    testWidgets('L1: LivenessStepView renders DG2 reference thumbnail alongside SIMULASI / DEMO badges', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            backgroundColor: const Color(0xFF0A0F1D),
            body: LivenessStepView(
              radarAnimation: const AlwaysStoppedAnimation<double>(0.0),
              livenessComplete: true,
              currentStageMessage: 'Simulasi: lolos',
              passportPhotoBytes: NfcTestFixtures.validSyntheticJpegBytes,
              onIssueTouristId: () {},
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(const Key('liveness_simulation_badge')), findsOneWidget);
      expect(find.text('SIMULASI / DEMO'), findsOneWidget);
      expect(find.byKey(const Key('liveness_dg2_reference_card')), findsOneWidget);
      expect(find.text('Foto Chip Paspor (DG2)'), findsOneWidget);
      expect(find.byType(Image), findsOneWidget);
    });

    testWidgets('L1: BtidCardWidget (full & mini) renders profilePhotoBytes when provided and icon fallback when null', (tester) async {
      final cred = _createTestBtidCredential(nationality: 'IDN');
      final photoBytes = NfcTestFixtures.validSyntheticJpegBytes;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                BtidCardWidget(credential: cred, isMini: false, profilePhotoBytes: photoBytes),
                BtidCardWidget(credential: cred, isMini: true, profilePhotoBytes: photoBytes),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(Image), findsNWidgets(2));
      expect(find.byIcon(Icons.person_rounded), findsNothing);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                BtidCardWidget(credential: cred, isMini: false),
                BtidCardWidget(credential: cred, isMini: true),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(Image), findsNothing);
      expect(find.byIcon(Icons.person_rounded), findsOneWidget);
      expect(find.byIcon(Icons.verified_user_rounded), findsNWidgets(2));
    });

    testWidgets('L1: TabProfile & TabId display encrypted local photo, dynamic country flag, and dynamic PA details without UK hardcodes', (tester) async {
      final idnCred = _createTestBtidCredential(
        nationality: 'IDN',
        authSummary: const PassportAuthSummary(
          issuingCountry: 'IDN',
          paStatus: 'unverifiedNoTrustAnchor',
          dscSerial: '445566',
          dg1Matched: true,
          dg2Matched: true,
        ),
      );
      final photoBytes = NfcTestFixtures.validSyntheticJpegBytes;

      final container = ProviderContainer(
        overrides: [
          btidCredentialProvider.overrideWith((ref) => _StaticBtidNotifier(idnCred)),
          localPassportPhotoProvider.overrideWith((ref) async => photoBytes),
          walletSecretsProvider.overrideWith(
            (ref) async => {'mnemonic': null, 'privateKey': null},
          ),
        ],
      );
      addTearDown(container.dispose);

      // Uji TabProfile
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: TabProfile()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('🇮🇩'), findsOneWidget);
      expect(find.text('🇬🇧'), findsNothing);
      expect(find.text('Foto Chip Paspor (Terenkripsi Lokal)'), findsOneWidget);
      expect(find.byType(Image), findsOneWidget);
      expect(find.text('CHIP AUTHENTICATED · UNVERIFIED TRUST ANCHOR'), findsOneWidget);

      // Buka dialog Driving Credential -> pastikan tidak ada UK DVLA hardcoded
      await tester.tap(find.text('Driving Credential Status'));
      await tester.pumpAndSettle();
      expect(find.textContaining('United Kingdom (DVLA)'), findsNothing);
      expect(find.text('Holder Nationality: IDN'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      // Uji TabId
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: TabId()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(Image), findsOneWidget);

      await tester.tap(find.byIcon(Icons.info_outline_rounded));
      await tester.pumpAndSettle();

      expect(find.textContaining('HM Passport Office'), findsNothing);
      expect(find.text('IDN · UNVERIFIED_NO_TRUST_ANCHOR'), findsOneWidget);
      expect(find.text('IDN · UNVERIFIED_NO_TRUST_ANCHOR (DSC Valid)'), findsOneWidget);
    });

    testWidgets('L1: TabHome mini card renders local passport photo from provider', (tester) async {
      final idnCred = _createTestBtidCredential(nationality: 'IDN');
      final photoBytes = NfcTestFixtures.validSyntheticJpegBytes;

      final container = ProviderContainer(
        overrides: [
          btidCredentialProvider.overrideWith((ref) => _StaticBtidNotifier(idnCred)),
          localPassportPhotoProvider.overrideWith((ref) async => photoBytes),
          tokenNotifierProvider.overrideWith((ref) => _FakeTokenNotifier()),
          verificationControllerProvider.overrideWith(
            (ref) => _FakeVerificationNotifier(ref),
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: TabHome(onNavigateToTab: (_) {}),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(BtidCardWidget), findsOneWidget);
      expect(find.byType(Image), findsOneWidget);
    });

    testWidgets('L1: BtidIssuedScreen saves DG2 photo encrypted locally, attaches PA summary, and never transmits photo bytes (R9)', timeout: const Timeout(Duration(seconds: 15)), (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('qrypta_issued_test_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final vault = PassportPhotoStorageService(
        keyStore: _InMemoryWidgetKeyStore(),
        baseDirectoryProvider: () async => tempDir,
      );
      final photoBytes = NfcTestFixtures.validSyntheticJpegBytes;
      final transmittedBodies = <String>[];

      final issuanceClient = http_testing.MockClient((req) async {
        transmittedBodies.add(req.body);
        if (req.url.path.contains('/immigration/evoa')) {
          return http.Response(
            jsonEncode({
              'data': {
                'visaType': 'Visit Visa',
                'stayExpiry': '2027-01-15',
              },
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (req.url.path.contains('/credentials/btid')) {
          return http.Response(
            jsonEncode({
              'status': 'success',
              'data': {
                'btidNumber': 'BTID-2026-9900-1122',
                'issuedAt': '2026-12-03T08:00:00Z',
                'expiresAt': '2027-01-15',
              },
            }),
            201,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('{"error":"not found"}', 404);
      });

      final auditClient = http_testing.MockClient((req) async {
        transmittedBodies.add(req.body);
        return http.Response(
          jsonEncode({
            'status': 'success',
            'correlation_id': 'CORR-TEST-01',
            'data': {'txHash': '0x1234567890abcdef'},
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final notifier = _StaticBtidNotifier(null);
      final futureMrz = MrzParser.parse(
        'P<IDNWIDODO<<SARI<<<<<<<<<<<<<<<<<<<<<<<<<<<',
        'X123456789IDN9001015F3201015<<<<<<<<<<<<<<02',
      );
      const authSummary = PassportAuthSummary(
        issuingCountry: 'IDN',
        paStatus: 'unverifiedNoTrustAnchor',
        dscSerial: '778899',
        dg1Matched: true,
        dg2Matched: true,
      );

      final container = ProviderContainer(
        overrides: [
          authRepositoryProvider.overrideWith((ref) => _FakeAuthRepository()),
          passportPhotoStorageProvider.overrideWith((ref) => vault),
          btidCredentialProvider.overrideWith((ref) => notifier),
          btidIssuanceServiceProvider.overrideWith(
            (ref) => BtidIssuanceService(
              httpClient: issuanceClient,
              baseUrl: 'https://staging.example.test/api/v1',
            ),
          ),
          blockchainServiceProvider.overrideWith(
            (ref) => _FakeBlockchainService(
              VerificationTransactionService(
                null,
                auditClient,
                OutboxRepository(),
                _InMemoryAuditStorageService(),
              ),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: BtidIssuedScreen(
              mrzResult: futureMrz,
              facePhotoBytes: photoBytes,
              passportAuthSummary: authSummary,
            ),
          ),
        ),
      );

      for (int i = 0; i < 25; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
        if (find.text('Your Bali Tourist ID is Ready').evaluate().isNotEmpty) {
          break;
        }
      }
      await tester.pumpAndSettle();

      expect(find.text('Your Bali Tourist ID is Ready'), findsOneWidget);
      expect(find.byType(BtidCardWidget), findsOneWidget);
      expect(find.byType(Image), findsOneWidget);

      // Verifikasi foto tersimpan terenkripsi di vault lokal
      await tester.runAsync(() async {
        expect(await vault.hasPhoto(), isTrue);
        expect(await vault.loadPhoto(), equals(photoBytes));
      });

      // Verifikasi summary non-PII terpasang pada kredensial lokal
      expect(notifier.state?.passportAuthSummary?.issuingCountry, equals('IDN'));
      expect(notifier.state?.passportAuthSummary?.paStatus, equals('unverifiedNoTrustAnchor'));

      // Verifikasi Golden Rule R9: byte foto tidak pernah dikirim ke server/audit
      final jpegB64 = base64Encode(photoBytes);
      for (final body in transmittedBodies) {
        expect(body.contains(jpegB64), isFalse);
        expect(body.contains('facePhotoBytes'), isFalse);
        expect(body.contains('rawDg2'), isFalse);
      }
    });
  });
}

class _InMemoryWidgetKeyStore implements PassportPhotoKeyStore {
  final Map<String, String> _store = <String, String>{};

  @override
  Future<String?> read(String key) async => _store[key];

  @override
  Future<void> write(String key, String value) async {
    _store[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    _store.remove(key);
  }
}

class _InMemoryAuditStorageService implements AuditStorageService {
  final List<AuditTransactionModel> _items = <AuditTransactionModel>[];

  @override
  List<AuditTransactionModel> get memoryCache => List.unmodifiable(_items);

  @override
  Future<List<AuditTransactionModel>> getAuditTransactions() async =>
      List.unmodifiable(_items);

  @override
  Future<void> saveAuditTransaction(AuditTransactionModel audit) async {
    _items.insert(0, audit);
  }
}

class _FakeAuthRepository implements AuthenticationRepository {
  final Map<String, String> _values = <String, String>{};

  @override
  Future<String> generateMnemonic() async =>
      'abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about';

  @override
  Future<String> getChecksumAddress(String privateKey) async =>
      '0x71CB05EE1b1F506fF321Da3CE92a540AC401B4D0';

  @override
  Future<String?> getPin() async => _values['pin'];

  @override
  Future<String?> getPrivateKey() async => _values['privateKey'];

  @override
  Future<String> getPrivateKeyFromMnemonic(String mnemonic) async =>
      '0x0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

  @override
  Future<String> getPublicKey(String privateKey) async => '0x04pubkey';

  @override
  Future<bool> isMnemonicValid(String mnemonic) async => true;

  @override
  Future<void> saveMnemonic(String mnemonic) async {
    _values['mnemonic'] = mnemonic;
  }

  @override
  Future<void> savePin(String pin) async {
    _values['pin'] = pin;
  }

  @override
  Future<void> savePrivateKey(String privateKey) async {
    _values['privateKey'] = privateKey;
  }

  @override
  Future<bool> verifyPin(String pin) async => _values['pin'] == pin;
}

class _FakeBlockchainService implements BlockchainService {
  @override
  late final VerificationTransactionService verification;

  _FakeBlockchainService(this.verification);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeTokenNotifier extends StateNotifier<AsyncValue<List<TokenModel>>>
    implements TokenNotifier {
  _FakeTokenNotifier() : super(const AsyncValue.data([]));

  @override
  Future<void> fetchUserTokens() async {}
}

class _FakeVerificationNotifier extends VerificationNotifier {
  _FakeVerificationNotifier(Ref ref)
      : super(ref, VerificationTransactionService());

  @override
  Future<void> loadAuditHistory() async {}
}

class _StaticBtidNotifier extends BtidCredentialNotifier {
  _StaticBtidNotifier(BtidCredentialModel? initial) {
    state = initial;
  }

  @override
  Future<void> loadCredential() async {}

  @override
  Future<void> saveCredential(BtidCredentialModel credential) async {
    state = credential;
  }
}

BtidCredentialModel _createTestBtidCredential({
  required String nationality,
  PassportAuthSummary? authSummary,
}) {
  return BtidCredentialModel(
    btidNumber: 'BTID-2026-3040-5060',
    fullName: 'DEWI LESTARI',
    nationality: nationality,
    passportMasked: 'C12••••78',
    dob: '1993-07-21',
    docExpiry: '2032-07-21',
    visaType: 'Visit Visa',
    arrivalDate: '2026-12-01',
    stayExpiry: '2026-12-31',
    levyStatus: 'paid',
    walletAddress: '0x4444444444444444444444444444444444444444',
    issuedAt: DateTime.utc(2026, 12, 1),
    passportAuthSummary: authSummary,
  );
}
