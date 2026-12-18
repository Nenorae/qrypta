// test/phase3_android_hardening_test.dart

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:graphql_flutter/graphql_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' as http_testing;
import 'package:qrypta/src/core/config/app_config.dart';
import 'package:qrypta/src/core/config/config_validator.dart';
import 'package:qrypta/src/core/data/models/audit_transaction_model.dart';
import 'package:qrypta/src/core/data/models/btid_credential_model.dart';
import 'package:qrypta/src/core/data/models/token_model.dart';
import 'package:qrypta/src/core/error/app_failure.dart';
import 'package:qrypta/src/core/outbox/outbox_item.dart';
import 'package:qrypta/src/core/outbox/outbox_repository.dart';
import 'package:qrypta/src/core/outbox/outbox_worker.dart';
import 'package:qrypta/src/core/providers/foundation_providers.dart';
import 'package:qrypta/src/core/services/authentication_service.dart';
import 'package:qrypta/src/core/services/blockchain/audit_storage_service.dart';
import 'package:qrypta/src/core/services/blockchain/blockchain_service.dart';
import 'package:qrypta/src/core/services/blockchain/erc20_service.dart';
import 'package:qrypta/src/core/services/blockchain/wallet_nonce_manager.dart';
import 'package:qrypta/src/core/services/realtime/realtime_channel_service.dart';
import 'package:qrypta/src/core/services/sync/startup_sync_coordinator.dart';
import 'package:qrypta/src/core/transaction/state_machine/tx_intent.dart';
import 'package:qrypta/src/core/transaction/state_machine/tx_intent_repository.dart';
import 'package:qrypta/src/core/transaction/state_machine/tx_state.dart';
import 'package:qrypta/src/core/utils/uuid_util.dart';
import 'package:qrypta/src/features/authentication/domain/repositories/authentication_repository.dart';
import 'package:qrypta/src/features/authentication/domain/usecases/get_private_key_usecase.dart';
import 'package:qrypta/src/features/authentication/presentation/providers/auth_providers.dart';
import 'package:qrypta/src/features/authentication/presentation/providers/btid_provider.dart';
import 'package:qrypta/src/features/tokens/presentation/providers/token_provider.dart';
import 'package:qrypta/src/features/transaction/logic/payment_controller.dart';
import 'package:qrypta/src/features/transaction/logic/send_controller.dart';
import 'package:web3dart/crypto.dart';
import 'package:web3dart/web3dart.dart';

Map<String, dynamic> _buildMockReceiptMap({
  required String txHash,
  required bool success,
  String blockHex = '0x400',
}) {
  return {
    'transactionHash': txHash,
    'transactionIndex': '0x0',
    'blockHash': '0xaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
    'blockNumber': blockHex,
    'from': '0x1111111111111111111111111111111111111111',
    'to': '0x338f940f4231662dd9a689ddc4691450de932be5',
    'cumulativeGasUsed': '0x5208',
    'gasUsed': '0x5208',
    'status': success ? '0x1' : '0x0',
    'logs': <dynamic>[],
  };
}

class _TestBtidNotifier extends BtidCredentialNotifier {
  _TestBtidNotifier(BtidCredentialModel? initial) {
    state = initial;
  }

  @override
  Future<void> loadCredential() async {}

  @override
  Future<void> saveCredential(BtidCredentialModel credential) async {
    state = credential;
  }
}

class _TestTokenNotifier extends StateNotifier<AsyncValue<List<TokenModel>>>
    implements TokenNotifier {
  int fetchCount = 0;

  _TestTokenNotifier() : super(const AsyncValue.data([]));

  @override
  Future<void> fetchUserTokens() async {
    fetchCount++;
  }
}

class _FakeAuthRepo implements AuthenticationRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeGetPrivateKeyUseCase extends GetPrivateKeyUseCase {
  final Future<String?> Function() _handler;

  _FakeGetPrivateKeyUseCase(this._handler) : super(_FakeAuthRepo());

  @override
  Future<String?> call() => _handler();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const testPrivateKeyHex =
      '4c0883a69102937d6231471b3dbb6832dbca04a98113a19e6fd4f263402d6aec';
  final testEthKey = EthPrivateKey.fromHex(testPrivateKeyHex);
  final testWalletAddress = testEthKey.address.hexEip55;

  tearDown(() {
    AuthenticationService.debugBypassAuth = null;
    AppConfig.resetTestOverrides();
  });

  group('Fase 3 P0 #1: txRecoveryServiceProvider Web3Client Injection', () {
    test('txRecoveryServiceProvider injects Web3Client and polls receipt until mined via provider', () async {
      const txHash =
          '0x1111222233334444555566667777888899990000aaaabbbbccccddddeeeeffff';
      int receiptPolls = 0;

      final mockRpcHttp = http_testing.MockClient((request) async {
        final req = jsonDecode(request.body) as Map<String, dynamic>;
        final method = req['method'] as String;
        if (method == 'eth_getTransactionReceipt') {
          receiptPolls++;
          return http.Response(
            jsonEncode({
              'jsonrpc': '2.0',
              'id': req['id'],
              'result': receiptPolls >= 2
                  ? _buildMockReceiptMap(txHash: txHash, success: true, blockHex: '0x2a')
                  : null,
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response(
          jsonEncode({'jsonrpc': '2.0', 'id': req['id'], 'result': '0x539'}),
          200,
        );
      });

      final web3Client = Web3Client('https://besu.nenorae.my.id', mockRpcHttp);
      final qlClient = GraphQLClient(
        link: HttpLink('https://indexer.nenorae.my.id/graphql'),
        cache: GraphQLCache(),
      );
      final blockchainService = BlockchainService(web3Client, qlClient);
      final intentRepo = TxIntentRepository();

      final container = ProviderContainer(
        overrides: [
          txIntentRepositoryProvider.overrideWithValue(intentRepo),
          blockchainServiceProvider.overrideWithValue(blockchainService),
        ],
      );
      addTearDown(container.dispose);

      final recovery = container.read(txRecoveryServiceProvider);
      final receipt = await recovery.pollReceiptUntilMined(
        txHash,
        pollInterval: const Duration(milliseconds: 20),
        timeout: const Duration(seconds: 2),
      );

      expect(receipt.status, isTrue);
      expect(receipt.blockNumber.blockNum, equals(0x2a));
      expect(receiptPolls, greaterThanOrEqualTo(2));
    });

    test('txRecoveryServiceProvider.recoverUnresolvedIntents confirms mined tx and reverts 0x0 tx', () async {
      const confirmedHash =
          '0xaaaa1111222233334444555566667777888899990000aaaabbbbccccddddeeee';
      const revertedHash =
          '0xbbbb1111222233334444555566667777888899990000aaaabbbbccccddddeeee';

      final mockRpcHttp = http_testing.MockClient((request) async {
        final req = jsonDecode(request.body) as Map<String, dynamic>;
        final method = req['method'] as String;
        if (method == 'eth_getTransactionReceipt') {
          final targetHash = (req['params'] as List).first as String;
          if (targetHash == confirmedHash) {
            return http.Response(
              jsonEncode({
                'jsonrpc': '2.0',
                'id': req['id'],
                'result': _buildMockReceiptMap(
                  txHash: confirmedHash,
                  success: true,
                  blockHex: '0x64',
                ),
              }),
              200,
            );
          }
          if (targetHash == revertedHash) {
            return http.Response(
              jsonEncode({
                'jsonrpc': '2.0',
                'id': req['id'],
                'result': _buildMockReceiptMap(
                  txHash: revertedHash,
                  success: false,
                  blockHex: '0x65',
                ),
              }),
              200,
            );
          }
        }
        return http.Response(jsonEncode({'jsonrpc': '2.0', 'id': req['id'], 'result': null}), 200);
      });

      final web3Client = Web3Client('https://besu.nenorae.my.id', mockRpcHttp);
      final qlClient = GraphQLClient(
        link: HttpLink('https://indexer.nenorae.my.id/graphql'),
        cache: GraphQLCache(),
      );
      final blockchainService = BlockchainService(web3Client, qlClient);
      final intentRepo = TxIntentRepository();

      final pendingConfirmed = TxIntent(
        intentId: UuidUtil.generateV4(),
        kind: 'levy',
        ref: 'LVY-100001',
        from: testWalletAddress,
        to: '0x3565E871c841A8cE127B0e05Eb512a865F93845B',
        amount: '150000000000000000000000',
        txHash: confirmedHash,
        state: TxState.pending,
        createdAt: DateTime.now().subtract(const Duration(seconds: 10)),
        updatedAt: DateTime.now().subtract(const Duration(seconds: 10)),
      );
      final pendingReverted = TxIntent(
        intentId: UuidUtil.generateV4(),
        kind: 'qris',
        ref: 'PAY-100002',
        from: testWalletAddress,
        to: '0x3311A9908f8718E237ADE73708ab59f212284be0',
        amount: '50000000000000000000000',
        txHash: revertedHash,
        state: TxState.pending,
        createdAt: DateTime.now().subtract(const Duration(seconds: 10)),
        updatedAt: DateTime.now().subtract(const Duration(seconds: 10)),
      );

      await intentRepo.saveIntent(pendingConfirmed);
      await intentRepo.saveIntent(pendingReverted);

      final container = ProviderContainer(
        overrides: [
          txIntentRepositoryProvider.overrideWithValue(intentRepo),
          blockchainServiceProvider.overrideWithValue(blockchainService),
        ],
      );
      addTearDown(container.dispose);

      final recovered = await container.read(txRecoveryServiceProvider).recoverUnresolvedIntents();
      final byRef = {for (final i in recovered) i.ref: i};

      expect(byRef['LVY-100001']?.state, equals(TxState.confirmed));
      expect(byRef['LVY-100001']?.blockNumber, equals(BigInt.from(0x64)));
      expect(byRef['PAY-100002']?.state, equals(TxState.reverted));
    });
  });

  group('Fase 3 P0 #2 & #4: StartupSyncCoordinator Recovery & Outbox Lifecycle', () {
    test('initializeOnStartup recovers confirmed levy safely offline-resilient, updates BTID & starts OutboxWorker', () async {
      const confirmedLevyHash =
          '0xcccc1111222233334444555566667777888899990000aaaabbbbccccddddeeee';

      final mockRpcHttp = http_testing.MockClient((request) async {
        final req = jsonDecode(request.body) as Map<String, dynamic>;
        final method = req['method'] as String;
        if (method == 'eth_getTransactionReceipt') {
          return http.Response(
            jsonEncode({
              'jsonrpc': '2.0',
              'id': req['id'],
              'result': _buildMockReceiptMap(
                txHash: confirmedLevyHash,
                success: true,
                blockHex: '0x7b',
              ),
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'jsonrpc': '2.0', 'id': req['id'], 'result': null}), 200);
      });

      final web3Client = Web3Client('https://besu.nenorae.my.id', mockRpcHttp);
      final qlClient = GraphQLClient(
        link: HttpLink('https://indexer.nenorae.my.id/graphql'),
        cache: GraphQLCache(),
      );
      final outboxRepo = OutboxRepository();
      final auditStorage = AuditStorageService();
      final blockchainService = BlockchainService(
        web3Client,
        qlClient,
        outboxRepository: outboxRepo,
        auditStorage: auditStorage,
      );
      final intentRepo = TxIntentRepository();

      await intentRepo.saveIntent(
        TxIntent(
          intentId: UuidUtil.generateV4(),
          kind: 'levy',
          ref: 'LVY-778899',
          from: testWalletAddress,
          to: '0x3565E871c841A8cE127B0e05Eb512a865F93845B',
          amount: '150000000000000000000000',
          txHash: confirmedLevyHash,
          state: TxState.pending,
          createdAt: DateTime.now().subtract(const Duration(seconds: 20)),
          updatedAt: DateTime.now().subtract(const Duration(seconds: 20)),
        ),
      );

      final initialCred = BtidCredentialModel(
        btidNumber: 'BTID-2026-5566-7788',
        fullName: 'Ari Pratama',
        nationality: 'IDN',
        passportMasked: 'A•••••99',
        dob: '1994-07-12',
        docExpiry: '2032-07-12',
        visaType: 'Tourist Visit Visa (B1)',
        arrivalDate: '2026-12-16',
        stayExpiry: '2027-01-15',
        levyStatus: 'unpaid',
        walletAddress: testWalletAddress,
        issuedAt: DateTime.now(),
      );

      final fakeTokenNotifier = _TestTokenNotifier();

      final mockOutboxHttp = http_testing.MockClient((req) async {
        throw const SocketException('Offline during startup');
      });

      final container = ProviderContainer(
        overrides: [
          txIntentRepositoryProvider.overrideWithValue(intentRepo),
          outboxRepositoryProvider.overrideWithValue(outboxRepo),
          auditStorageServiceProvider.overrideWithValue(auditStorage),
          blockchainServiceProvider.overrideWithValue(blockchainService),
          btidCredentialProvider.overrideWith((ref) => _TestBtidNotifier(initialCred)),
          tokenNotifierProvider.overrideWith((ref) => fakeTokenNotifier),
          outboxWorkerProvider.overrideWith((ref) {
            final worker = OutboxWorker(
              repository: outboxRepo,
              client: mockOutboxHttp,
              baseUrl: 'https://api.nenorae.my.id/api/v1',
            );
            ref.onDispose(worker.dispose);
            return worker;
          }),
        ],
      );
      addTearDown(container.dispose);

      final recovered = await container.read(startupSyncCoordinatorProvider).initializeOnStartup();

      expect(recovered.length, equals(1));
      expect(recovered.first.state, equals(TxState.confirmed));
      expect(container.read(outboxWorkerProvider).isPeriodicSyncActive, isTrue);

      final updatedCred = container.read(btidCredentialProvider);
      expect(updatedCred?.isLevyPaid, isTrue);
      expect(updatedCred?.levyReceiptRef, equals('LVY-778899'));
      expect(updatedCred?.levyTxHash, equals(confirmedLevyHash));

      final savedAudit = await auditStorage.findAuditByTxRef('LVY-778899');
      expect(savedAudit, isNotNull);
      expect(savedAudit?.status, equals('Paid'));
      expect(savedAudit?.txHash, equals(confirmedLevyHash));
      expect(fakeTokenNotifier.fetchCount, greaterThanOrEqualTo(1));
    });

    test('initializeOnStartup never throws when RPC is completely unreachable offline', () async {
      final offlineRpcHttp = http_testing.MockClient((request) async {
        throw const SocketException('No route to host');
      });

      final web3Client = Web3Client('https://besu.nenorae.my.id', offlineRpcHttp);
      final qlClient = GraphQLClient(
        link: HttpLink('https://indexer.nenorae.my.id/graphql'),
        cache: GraphQLCache(),
      );
      final outboxRepo = OutboxRepository();
      final auditStorage = AuditStorageService();
      final blockchainService = BlockchainService(
        web3Client,
        qlClient,
        outboxRepository: outboxRepo,
        auditStorage: auditStorage,
      );
      final intentRepo = TxIntentRepository();

      await intentRepo.saveIntent(
        TxIntent(
          intentId: UuidUtil.generateV4(),
          kind: 'qris',
          ref: 'PAY-OFFLINE-1',
          from: testWalletAddress,
          to: '0x3311A9908f8718E237ADE73708ab59f212284be0',
          amount: '50000',
          txHash: '0xdddd1111222233334444555566667777888899990000aaaabbbbccccddddeeee',
          state: TxState.pending,
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        ),
      );

      final container = ProviderContainer(
        overrides: [
          txIntentRepositoryProvider.overrideWithValue(intentRepo),
          outboxRepositoryProvider.overrideWithValue(outboxRepo),
          auditStorageServiceProvider.overrideWithValue(auditStorage),
          blockchainServiceProvider.overrideWithValue(blockchainService),
          btidCredentialProvider.overrideWith((ref) => _TestBtidNotifier(null)),
          tokenNotifierProvider.overrideWith((ref) => _TestTokenNotifier()),
          outboxWorkerProvider.overrideWith((ref) {
            final worker = OutboxWorker(
              repository: outboxRepo,
              client: offlineRpcHttp,
              baseUrl: 'https://api.nenorae.my.id/api/v1',
            );
            ref.onDispose(worker.dispose);
            return worker;
          }),
        ],
      );
      addTearDown(container.dispose);

      final recovered = await container.read(startupSyncCoordinatorProvider).initializeOnStartup();
      expect(recovered.length, equals(1));
      expect(recovered.first.state, equals(TxState.pending));
      expect(container.read(outboxWorkerProvider).isPeriodicSyncActive, isTrue);
    });

    test('OutboxWorker sync transitions AuditTransactionModel from pending_sync to synced on network recovery', () async {
      final outboxRepo = OutboxRepository();
      final auditStorage = AuditStorageService();
      final idempotencyKey = UuidUtil.generateV4();

      await auditStorage.saveAuditTransaction(
        AuditTransactionModel(
          auditRef: 'AUD-OFF-101',
          txRef: 'TX-OFF-101',
          actor: '0x1234',
          organisation: 'Bali Ocean Resort',
          action: 'Merchant access revoked',
          purpose: 'Revoke future access',
          sharedAttributesCount: 0,
          status: 'Revoked',
          timestamp: DateTime.now(),
          syncStatus: 'pending_sync',
          lastError: 'Pencabutan belum terkirim ke server.',
        ),
      );

      await outboxRepo.enqueue(
        OutboxItem(
          id: idempotencyKey,
          type: 'audit_revocation',
          endpoint: '/web3/verify-eip191',
          payload: {
            'uuid': 'BTID-2026-5566-7788',
            'walletAddress': testWalletAddress,
            'docType': 'BTID_REVOKE',
            'metadata': {
              'auditRef': 'AUD-OFF-101',
              'record': 'TX-OFF-101',
            },
          },
          nextAttemptAt: DateTime.now().subtract(const Duration(seconds: 2)),
          createdAt: DateTime.now(),
        ),
      );

      final mockHttp = http_testing.MockClient((request) async {
        expect(request.url.toString(), equals('https://api.nenorae.my.id/api/v1/web3/verify-eip191'));
        expect(request.headers['Idempotency-Key'], equals(idempotencyKey));
        return http.Response(
          jsonEncode({
            'success': true,
            'status': 'VERIFIED',
            'correlation_id': 'CORR-EIP191-555',
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final web3Client = Web3Client('https://besu.nenorae.my.id', mockHttp);
      final qlClient = GraphQLClient(
        link: HttpLink('https://indexer.nenorae.my.id/graphql'),
        cache: GraphQLCache(),
      );
      final blockchainService = BlockchainService(
        web3Client,
        qlClient,
        outboxRepository: outboxRepo,
        auditStorage: auditStorage,
      );

      final container = ProviderContainer(
        overrides: [
          outboxRepositoryProvider.overrideWithValue(outboxRepo),
          auditStorageServiceProvider.overrideWithValue(auditStorage),
          blockchainServiceProvider.overrideWithValue(blockchainService),
          btidCredentialProvider.overrideWith((ref) => _TestBtidNotifier(null)),
          outboxWorkerProvider.overrideWith((ref) {
            final worker = OutboxWorker(
              repository: outboxRepo,
              client: mockHttp,
              baseUrl: 'https://api.nenorae.my.id/api/v1',
              onItemSynced: (item, responsePayload) async {
                final metadata = item.payload['metadata'] as Map<String, dynamic>?;
                await auditStorage.markAuditSyncedByOutbox(
                  auditRef: metadata?['auditRef']?.toString(),
                  txRef: metadata?['record']?.toString(),
                  serverId: responsePayload?['correlation_id']?.toString(),
                );
              },
            );
            ref.onDispose(worker.dispose);
            return worker;
          }),
        ],
      );
      addTearDown(container.dispose);

      await container
          .read(startupSyncCoordinatorProvider)
          .onNetworkRecovered(rpcHealthy: false, ezsignHealthy: true);

      final outboxItem = await outboxRepo.getItemById(idempotencyKey);
      expect(outboxItem?.status, equals(OutboxStatus.sent));

      final syncedAudit = await auditStorage.findAuditByTxRef('TX-OFF-101');
      expect(syncedAudit?.syncStatus, equals('synced'));
      expect(syncedAudit?.serverId, equals('CORR-EIP191-555'));
      expect(syncedAudit?.lastError, isNull);
    });
  });

  group('Fase 3 P0 #3: In-Flight Guards & Consecutive Per-Wallet Nonce Serialization', () {
    test('PaymentNotifier rejects concurrent double-tap calls while payment is in flight', () async {
      AuthenticationService.debugBypassAuth = true;
      final authGate = Completer<String?>();

      final cred = BtidCredentialModel(
        btidNumber: 'BTID-2026-1111-2222',
        fullName: 'Dewi Anggraini',
        nationality: 'IDN',
        passportMasked: 'B•••••11',
        dob: '1991-01-01',
        docExpiry: '2031-01-01',
        visaType: 'Tourist Visit Visa (B1)',
        arrivalDate: '2026-12-16',
        stayExpiry: '2027-01-15',
        levyStatus: 'unpaid',
        walletAddress: testWalletAddress,
        issuedAt: DateTime.now(),
      );

      final dummyRpc = Web3Client('https://besu.nenorae.my.id', http_testing.MockClient((_) async => http.Response('{}', 200)));
      final dummyQl = GraphQLClient(
        link: HttpLink('https://indexer.nenorae.my.id/graphql'),
        cache: GraphQLCache(),
      );
      final dummyBlockchain = BlockchainService(dummyRpc, dummyQl);

      final container = ProviderContainer(
        overrides: [
          blockchainServiceProvider.overrideWithValue(dummyBlockchain),
          btidCredentialProvider.overrideWith((ref) => _TestBtidNotifier(cred)),
          getPrivateKeyUseCaseProvider.overrideWithValue(
            _FakeGetPrivateKeyUseCase(() => authGate.future),
          ),
        ],
      );
      addTearDown(container.dispose);

      final notifier = container.read(paymentControllerProvider.notifier);

      final firstCall = notifier.payTouristLevy(paymentMethod: 'wallet');
      await pumpEventQueue();
      expect(container.read(paymentControllerProvider).isLoading, isTrue);

      await expectLater(
        () => notifier.payTouristLevy(paymentMethod: 'wallet'),
        throwsA(isA<ValidationFailure>()),
      );

      await expectLater(
        () => notifier.payQrisMerchant(
          merchantName: 'Bali Coffee House',
          merchantId: 'MCH-3311',
          merchantAddress: '0x3311A9908f8718E237ADE73708ab59f212284be0',
          amountIdr: 50000,
        ),
        throwsA(isA<ValidationFailure>()),
      );

      authGate.complete(null);
      await expectLater(firstCall, throwsA(isA<ValidationFailure>()));
      expect(container.read(paymentControllerProvider).isLoading, isFalse);
      expect(container.read(paymentControllerProvider).isTransferring, isFalse);
    });

    test('SendController ignores concurrent double-tap when isSending is already true', () async {
      final keyGate = Completer<String?>();
      int getKeyCalls = 0;

      final dummyRpc = Web3Client('https://besu.nenorae.my.id', http_testing.MockClient((_) async => http.Response('{}', 200)));
      final dummyQl = GraphQLClient(
        link: HttpLink('https://indexer.nenorae.my.id/graphql'),
        cache: GraphQLCache(),
      );
      final dummyBlockchain = BlockchainService(dummyRpc, dummyQl);

      final container = ProviderContainer(
        overrides: [
          blockchainServiceProvider.overrideWithValue(dummyBlockchain),
          getPrivateKeyUseCaseProvider.overrideWithValue(
            _FakeGetPrivateKeyUseCase(() {
              getKeyCalls++;
              return keyGate.future;
            }),
          ),
        ],
      );
      addTearDown(container.dispose);

      final controller = container.read(sendControllerProvider.notifier);
      controller.addressController.text = '0x3311A9908f8718E237ADE73708ab59f212284be0';
      controller.amountController.text = '10';

      final firstSend = controller.send();
      await pumpEventQueue();
      expect(container.read(sendControllerProvider).isSending, isTrue);

      await controller.send();
      expect(getKeyCalls, equals(1));

      keyGate.complete(null);
      await firstSend;
      expect(container.read(sendControllerProvider).isSending, isFalse);
    });

    test('WalletNonceManager + Erc20Service assign strictly monotonic pending nonces for concurrent rapid txs', () async {
      final List<int> submittedNonces = [];
      final List<String> blockTagsQueried = [];

      final mockRpcHttp = http_testing.MockClient((request) async {
        final req = jsonDecode(request.body) as Map<String, dynamic>;
        final method = req['method'] as String;
        final params = req['params'] as List<dynamic>;

        if (method == 'eth_gasPrice') {
          return http.Response(jsonEncode({'jsonrpc': '2.0', 'id': req['id'], 'result': '0x0'}), 200);
        }
        if (method == 'eth_getTransactionCount') {
          blockTagsQueried.add(params[1].toString());
          // Simulasikan node RPC yang lambat memajukan pending count ke 8
          return http.Response(jsonEncode({'jsonrpc': '2.0', 'id': req['id'], 'result': '0x7'}), 200);
        }
        if (method == 'eth_estimateGas') {
          return http.Response(jsonEncode({'jsonrpc': '2.0', 'id': req['id'], 'result': '0x15f90'}), 200);
        }
        if (method == 'eth_sendRawTransaction') {
          final rawHex = params.first as String;
          final rawBytes = hexToBytes(rawHex);
          // Decode RLP transaction list untuk memeriksa nonce pada byte awal payload legacy tx
          // atau cukup verifikasi keunikan hash & pencatatan urutan call
          final txHash = '0x${bytesToHex(keccak256(rawBytes))}';
          // Pada RLP tx dengan nonce 7..9 (< 128), field pertama RLP list adalah byte tunggal
          final nonceByte = rawBytes[2];
          submittedNonces.add(nonceByte);
          return http.Response(jsonEncode({'jsonrpc': '2.0', 'id': req['id'], 'result': txHash}), 200);
        }
        return http.Response(jsonEncode({'jsonrpc': '2.0', 'id': req['id'], 'result': '0x0'}), 200);
      });

      final client = Web3Client('https://besu.nenorae.my.id', mockRpcHttp);
      final nonceManager = WalletNonceManager();
      final erc20 = Erc20Service(client, nonceManager: nonceManager, chainId: 1337);

      final results = await Future.wait([
        erc20.sendErc20Token(
          privateKey: testPrivateKeyHex,
          contractHex: '0x338F940F4231662Dd9a689DdC4691450de932Be5',
          recipientHex: '0x3311A9908f8718E237ADE73708ab59f212284be0',
          amount: BigInt.from(1000),
        ),
        erc20.sendErc20Token(
          privateKey: testPrivateKeyHex,
          contractHex: '0x338F940F4231662Dd9a689DdC4691450de932Be5',
          recipientHex: '0x3311A9908f8718E237ADE73708ab59f212284be0',
          amount: BigInt.from(2000),
        ),
        erc20.sendErc20Token(
          privateKey: testPrivateKeyHex,
          contractHex: '0x338F940F4231662Dd9a689DdC4691450de932Be5',
          recipientHex: '0x3311A9908f8718E237ADE73708ab59f212284be0',
          amount: BigInt.from(3000),
        ),
      ]);

      expect(results.toSet().length, equals(3));
      expect(blockTagsQueried, everyElement(equals('pending')));
      expect(submittedNonces, equals([7, 8, 9]));
    });

    test('WalletNonceManager resyncs and retries once when RPC rejects with nonce too low', () async {
      int getCountCalls = 0;
      int sendCalls = 0;
      final List<int> attemptedNonces = [];

      final mockRpcHttp = http_testing.MockClient((request) async {
        final req = jsonDecode(request.body) as Map<String, dynamic>;
        final method = req['method'] as String;
        final params = req['params'] as List<dynamic>;

        if (method == 'eth_gasPrice') {
          return http.Response(jsonEncode({'jsonrpc': '2.0', 'id': req['id'], 'result': '0x0'}), 200);
        }
        if (method == 'eth_getTransactionCount') {
          getCountCalls++;
          final hexNonce = getCountCalls == 1 ? '0x2' : '0x5';
          return http.Response(jsonEncode({'jsonrpc': '2.0', 'id': req['id'], 'result': hexNonce}), 200);
        }
        if (method == 'eth_estimateGas') {
          return http.Response(jsonEncode({'jsonrpc': '2.0', 'id': req['id'], 'result': '0x15f90'}), 200);
        }
        if (method == 'eth_sendRawTransaction') {
          sendCalls++;
          final rawBytes = hexToBytes(params.first as String);
          attemptedNonces.add(rawBytes[2]);
          if (sendCalls == 1) {
            return http.Response(
              jsonEncode({
                'jsonrpc': '2.0',
                'id': req['id'],
                'error': {'code': -32000, 'message': 'nonce too low'},
              }),
              200,
            );
          }
          final txHash = '0x${bytesToHex(keccak256(rawBytes))}';
          return http.Response(jsonEncode({'jsonrpc': '2.0', 'id': req['id'], 'result': txHash}), 200);
        }
        return http.Response(jsonEncode({'jsonrpc': '2.0', 'id': req['id'], 'result': '0x0'}), 200);
      });

      final client = Web3Client('https://besu.nenorae.my.id', mockRpcHttp);
      final erc20 = Erc20Service(client, nonceManager: WalletNonceManager(), chainId: 1337);

      final txHash = await erc20.sendErc20Token(
        privateKey: testPrivateKeyHex,
        contractHex: '0x338F940F4231662Dd9a689DdC4691450de932Be5',
        recipientHex: '0x3311A9908f8718E237ADE73708ab59f212284be0',
        amount: BigInt.from(1500),
      );

      expect(txHash, startsWith('0x'));
      expect(sendCalls, equals(2));
      expect(attemptedNonces, equals([2, 5]));
    });
  });

  group('Fase 3 P2 #7–#9: WS URL Derivation, Hardening Android, & Production Env', () {
    test('RealtimeChannelService.deriveWsUrl parses scheme cleanly without wss://https:// or fake domain', () {
      expect(
        RealtimeChannelService.deriveWsUrl('https://api.nenorae.my.id/api/v1'),
        equals('wss://api.nenorae.my.id/api/v1/ws/handshake'),
      );
      expect(
        RealtimeChannelService.deriveWsUrl('https://api.nenorae.my.id/api/v1/'),
        equals('wss://api.nenorae.my.id/api/v1/ws/handshake'),
      );
      expect(
        RealtimeChannelService.deriveWsUrl('http://10.0.2.2:3000/api/v1'),
        equals('ws://10.0.2.2:3000/api/v1/ws/handshake'),
      );
      expect(
        RealtimeChannelService.deriveWsUrl('https://api.nenorae.my.id/api/v1/ws/handshake'),
        equals('wss://api.nenorae.my.id/api/v1/ws/handshake'),
      );
      expect(RealtimeChannelService.deriveWsUrl(''), isEmpty);
      expect(RealtimeChannelService.deriveWsUrl('   '), isEmpty);
      expect(
        RealtimeChannelService.deriveWsUrl('https://api.nenorae.my.id/api/v1'),
        isNot(contains('wss://https://')),
      );
    });

    test('Production config (env/prod.json & env/prod.example.json) passes ConfigValidator without dummy endpoints', () {
      final prodFile = File('env/prod.json');
      final prodExampleFile = File('env/prod.example.json');
      expect(prodExampleFile.existsSync(), isTrue);

      final targetFile = prodFile.existsSync() ? prodFile : prodExampleFile;
      final map = jsonDecode(targetFile.readAsStringSync()) as Map<String, dynamic>;

      expect(map['FLAVOR'], equals('prod'));
      expect(map['RPC_URL'], equals('https://besu.nenorae.my.id'));
      expect(map['GRAPHQL_URL'], equals('https://indexer.nenorae.my.id/graphql'));
      expect(map['EZSIGN_API_URL'], equals('https://api.nenorae.my.id/api/v1'));
      expect(map['CHAIN_ID'], equals('1337'));
      expect(map['IDRT_CONTRACT_ADDRESS'], equals('0x338F940F4231662Dd9a689DdC4691450de932Be5'));

      final errors = ConfigValidator.validateValues(
        flavor: map['FLAVOR'].toString(),
        rpcUrl: map['RPC_URL'].toString(),
        chainId: int.parse(map['CHAIN_ID'].toString()),
        graphqlUrl: map['GRAPHQL_URL'].toString(),
        ezsignUrl: map['EZSIGN_API_URL'].toString(),
        idrtContractAddress: map['IDRT_CONTRACT_ADDRESS'].toString(),
        idrtDecimals: int.parse(map['IDRT_DECIMALS'].toString()),
        bapendaTreasuryAddress: map['BAPENDA_TREASURY_ADDRESS'].toString(),
      );
      expect(errors, isEmpty);
    });

    test('Android main network_security_config & AndroidManifest disable cleartext and remove 100.73.28.17', () {
      final netSec = File('android/app/src/main/res/xml/network_security_config.xml').readAsStringSync();
      final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();

      expect(netSec.contains('cleartextTrafficPermitted="false"'), isTrue);
      expect(netSec.contains('100.73.28.17'), isFalse);
      expect(netSec.contains('<certificates src="user"'), isFalse);
      expect(manifest.contains('android:networkSecurityConfig="@xml/network_security_config"'), isTrue);
    });

    test('verify_web3_signature.js oracle script and L4 E19-E24 test sheet exist', () {
      final oracleFile = File('tools/verify_web3_signature.js');
      expect(oracleFile.existsSync(), isTrue);
      final sheet = File('docs/work/L4_E2E_TEST_SHEET.md').readAsStringSync();
      for (final scenario in ['E19', 'E20', 'E21', 'E22', 'E23', 'E24']) {
        expect(sheet.contains(scenario), isTrue);
      }
      expect(sheet.contains('0x539'), isTrue);
    });
  });
}
