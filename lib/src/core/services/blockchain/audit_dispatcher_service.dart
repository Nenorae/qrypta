// lib/src/core/services/blockchain/audit_dispatcher_service.dart

import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:qrypta/src/core/config/app_config.dart';
import 'package:qrypta/src/core/config/blockchain_config.dart';
import 'package:qrypta/src/core/data/models/actor_ref.dart';
import 'package:qrypta/src/core/data/models/audit_transaction_model.dart';
import 'package:qrypta/src/core/error/app_failure.dart';
import 'package:qrypta/src/core/error/network_exception_adapter.dart';
import 'package:qrypta/src/core/outbox/outbox_item.dart';
import 'package:qrypta/src/core/outbox/outbox_repository.dart';
import 'package:qrypta/src/core/services/blockchain/web3_eip712_signer.dart';
import 'package:qrypta/src/core/utils/uuid_util.dart';

/// Layanan pengiriman dan pencatatan audit transaksi finansial dan kredensial (Phase 2.3, 4.3, 5B.1).
/// Menggunakan alur EIP-712 Challenge-Sign ketat saat online dan EIP-191 signed outbox saat offline.
class AuditDispatcherService {
  final http.Client _httpClient;
  final OutboxRepository _outboxRepository;
  final Future<void> Function(AuditTransactionModel audit) _saveAuditCallback;

  static const String _serviceName = 'AuditDispatcher';

  AuditDispatcherService({
    required http.Client httpClient,
    required OutboxRepository outboxRepository,
    required Future<void> Function(AuditTransactionModel audit) saveAuditCallback,
  })  : _httpClient = httpClient,
        _outboxRepository = outboxRepository,
        _saveAuditCallback = saveAuditCallback;

  static String generateAuditRef() {
    final random = Random();
    final num = 100000 + random.nextInt(900000);
    return 'AUD-$num';
  }

  Future<({String syncStatus, String? correlationId, String? txHash, String? lastError})>
      _dispatchSignedWeb3Audit({
    required String uuid,
    required String walletAddress,
    required String privateKeyHex,
    required String docType,
    required Map<String, dynamic> metadata,
    required int timestamp,
    required String idempotencyKey,
    required String outboxType,
    required String offlinePendingMessage,
  }) async {
    if (privateKeyHex.trim().isEmpty) {
      throw const ValidationFailure(
        'Private key dompet Web3 wajib tersedia untuk menandatangani audit.',
      );
    }

    final baseUrl = BlockchainConfig.ezsignApiUrl;
    final verifyEndpoint = Web3Eip712Signer.buildEndpointUri(baseUrl, '/verify-identity');

    try {
      // 1. Minta challenge EIP-712 resmi & tandatangani digest kontrak dengan EthPrivateKey
      final signedChallenge = await Web3Eip712Signer.requestAndSignChallenge(
        httpClient: _httpClient,
        ezsignBaseUrl: baseUrl,
        privateKeyHex: privateKeyHex,
        uuid: uuid,
        walletAddress: walletAddress,
        docType: docType,
        metadata: metadata,
        timestamp: timestamp,
      );

      final middlewareBody = {
        'uuid': uuid,
        'client_type': 'web3',
        'walletAddress': signedChallenge.walletAddress,
        'signature': signedChallenge.signatureHex,
        'challengeId': signedChallenge.challengeId,
        'nonce': signedChallenge.nonce,
        'expiryTimestamp': signedChallenge.expiryTimestamp,
        'dataHash': signedChallenge.dataHash,
        'docType': docType,
        'metadata': metadata,
        'timestamp': timestamp,
      };

      final response = await _httpClient
          .post(
            verifyEndpoint,
            headers: {
              'Content-Type': 'application/json',
              'Idempotency-Key': idempotencyKey,
            },
            body: jsonEncode(middlewareBody),
          )
          .timeout(const Duration(seconds: 6));

      if (response.statusCode >= 200 && response.statusCode < 300) {
        try {
          final resJson = jsonDecode(response.body);
          if (resJson is Map<String, dynamic>) {
            final serverCorrelationId = resJson['correlation_id']?.toString() ??
                resJson['data']?['txHash']?.toString();
            final rawTx = resJson['data']?['txHash'] ?? resJson['txHash'];
            final anchorTxHash =
                (rawTx != null && rawTx.toString().startsWith('0x'))
                    ? rawTx.toString()
                    : null;
            return (
              syncStatus: 'synced',
              correlationId: serverCorrelationId,
              txHash: anchorTxHash,
              lastError: null,
            );
          }
        } on Object catch (e) {
          developer.log('Respon body non-JSON: $e', name: _serviceName);
          throw ServerRejected(
            'Respons body bukan format JSON valid dari server: $e',
            response.statusCode,
            'NON_JSON_RESPONSE',
          );
        }
      }

      throw NetworkExceptionAdapter.fromHttpResponse(
        response.statusCode,
        response.body,
      );
    } on Object catch (e) {
      // Penolakan kriptografis/validasi 4xx dari server tidak boleh disamarkan ke outbox
      if (e is ServerRejected && (e.status == 400 || e.status == 401 || e.status == 403 || e.status == 422)) {
        rethrow;
      }
      if (e is ValidationFailure) {
        rethrow;
      }

      developer.log(
        'Server tidak terjangkau saat challenge/verify ($docType), dialihkan ke outbox EIP-191: $e',
        name: _serviceName,
      );

      final canonicalOfflineMsg = jsonEncode({
        'uuid': uuid,
        'walletAddress': walletAddress.toLowerCase(),
        'docType': docType,
        'timestamp': timestamp,
        'metadata': metadata,
      });
      final eip191Sig = Web3Eip712Signer.signEip191Message(
        privateKeyHex: privateKeyHex,
        message: canonicalOfflineMsg,
      );

      final offlineBody = {
        'uuid': uuid,
        'walletAddress': walletAddress,
        'signature': eip191Sig,
        'canonicalMessage': canonicalOfflineMsg,
        'docType': docType,
        'metadata': metadata,
        'timestamp': timestamp,
      };

      await _outboxRepository.enqueue(
        OutboxItem(
          id: idempotencyKey,
          type: outboxType,
          endpoint: '/web3/verify-eip191',
          payload: offlineBody,
          nextAttemptAt: DateTime.now().add(const Duration(seconds: 5)),
          createdAt: DateTime.now(),
        ),
      );

      return (
        syncStatus: 'pending_sync',
        correlationId: null,
        txHash: null,
        lastError: offlinePendingMessage,
      );
    }
  }

  /// Records an on-chain Tourist Levy payment audit entry and dispatches to ezsign-core.
  Future<AuditTransactionModel> recordLevyPaymentAudit({
    required String levyRef,
    required String txHash,
    required String btid,
    required String amountFormatted,
    required String walletAddress,
    required String privateKeyHex,
    ActorRef? actor,
  }) async {
    final auditRef = generateAuditRef();
    final nowEpoch = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final idempotencyKey = UuidUtil.generateV4();

    final resolvedActor = actor ??
        ActorRef.fromCredential(
          walletAddress: walletAddress,
          btidNumber: btid,
        );

    final metadata = <String, dynamic>{
      'actor': resolvedActor.actorRef,
      'actorWallet': resolvedActor.walletAddress,
      'actorRef': resolvedActor.actorRef,
      'org': 'Bali Tourism Authority (Bapenda)',
      'role': 'Tourist',
      'action': 'Tourist Levy paid ($amountFormatted)',
      'purpose': 'Official Bali Tourist Levy Settlement',
      'record': levyRef,
      'result': 'Paid',
      'amount': amountFormatted,
      'walletAddress': walletAddress,
      'txHash': txHash,
      'auditRef': auditRef,
    };

    final dispatchResult = await _dispatchSignedWeb3Audit(
      uuid: btid,
      walletAddress: walletAddress,
      privateKeyHex: privateKeyHex,
      docType: 'BTID_LEVY_PAYMENT',
      metadata: metadata,
      timestamp: nowEpoch,
      idempotencyKey: idempotencyKey,
      outboxType: 'audit_levy',
      offlinePendingMessage: 'Audit server tertunda. Transaksi on-chain tetap sah.',
    );

    final audit = AuditTransactionModel(
      auditRef: auditRef,
      txRef: levyRef,
      txHash: txHash,
      actor: resolvedActor.name?.isNotEmpty == true ? resolvedActor.name! : resolvedActor.actorRef,
      organisation: 'Bali Tourism Authority (Bapenda)',
      action: 'Tourist Levy paid ($amountFormatted)',
      purpose: 'Official Bali Tourist Levy',
      sharedAttributesCount: 0,
      status: 'Paid',
      timestamp: DateTime.now(),
      syncStatus: dispatchResult.syncStatus,
      serverId: dispatchResult.correlationId,
      lastError: dispatchResult.lastError,
      actorWallet: resolvedActor.walletAddress,
      actorRef: resolvedActor.actorRef,
    );

    await _saveAuditCallback(audit);
    return audit;
  }

  /// Records an on-chain QRIS Merchant Payment audit entry and dispatches to ezsign-core.
  Future<AuditTransactionModel> recordQrisPaymentAudit({
    required String payRef,
    required String txHash,
    required String merchantName,
    required String merchantId,
    required String amountFormatted,
    required String walletAddress,
    required String privateKeyHex,
    String? itemDescription,
    ActorRef? actor,
  }) async {
    final auditRef = generateAuditRef();
    final nowEpoch = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final idempotencyKey = UuidUtil.generateV4();

    final resolvedActor = actor ??
        ActorRef.fromWallet(
          walletAddress: walletAddress,
        );

    final metadata = <String, dynamic>{
      'actor': resolvedActor.actorRef,
      'actorWallet': resolvedActor.walletAddress,
      'actorRef': resolvedActor.actorRef,
      'org': merchantName,
      'role': 'Customer',
      'action': 'QRIS Merchant Payment ($amountFormatted)',
      'purpose': 'Licensed Payment Settlement',
      'record': payRef,
      'merchantId': merchantId,
      'result': 'Paid',
      'amount': amountFormatted,
      'itemDescription': itemDescription ?? 'Merchant settlement',
      'walletAddress': walletAddress,
      'txHash': txHash,
      'auditRef': auditRef,
      'privacyGuarantee': 'Zero personal data or identity revealed to merchant',
    };

    final dispatchResult = await _dispatchSignedWeb3Audit(
      uuid: walletAddress,
      walletAddress: walletAddress,
      privateKeyHex: privateKeyHex,
      docType: 'BTID_QRIS_PAYMENT',
      metadata: metadata,
      timestamp: nowEpoch,
      idempotencyKey: idempotencyKey,
      outboxType: 'audit_qris',
      offlinePendingMessage: 'Audit server tertunda. Transaksi on-chain tetap sah.',
    );

    final audit = AuditTransactionModel(
      auditRef: auditRef,
      txRef: payRef,
      txHash: txHash,
      actor: resolvedActor.name?.isNotEmpty == true ? resolvedActor.name! : resolvedActor.actorRef,
      organisation: merchantName,
      action: 'QRIS Payment ($amountFormatted)',
      purpose: 'Payment Settlement',
      sharedAttributesCount: 0,
      status: 'Paid',
      timestamp: DateTime.now(),
      syncStatus: dispatchResult.syncStatus,
      serverId: dispatchResult.correlationId,
      lastError: dispatchResult.lastError,
      actorWallet: resolvedActor.walletAddress,
      actorRef: resolvedActor.actorRef,
    );

    await _saveAuditCallback(audit);
    return audit;
  }

  /// Records a credential issuance audit entry (Fase A - ScrIssued) and dispatches to ezsign-core.
  Future<AuditTransactionModel> recordCredentialIssuedAudit({
    required String btid,
    required String fullName,
    required String walletAddress,
    required String privateKeyHex,
  }) async {
    final auditRef = generateAuditRef();
    final nowEpoch = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final idempotencyKey = UuidUtil.generateV4();

    final actorRef = ActorRef.fromCredential(
      walletAddress: walletAddress,
      btidNumber: btid,
      name: fullName,
    );

    final metadata = <String, dynamic>{
      'actor': 'System (Bali Tourism Authority)',
      'actorWallet': walletAddress,
      'actorRef': actorRef.actorRef,
      'org': 'Bali Tourism Authority & Immigration',
      'role': 'Issuer',
      'action': 'Credential issued',
      'purpose': 'Identity onboarding',
      'record': btid,
      'result': 'Issued',
      'walletAddress': walletAddress,
      'auditRef': auditRef,
      'liveness': {
        'mode': AppConfig.effectiveLivenessMode.toUpperCase(),
        'verified': false,
      },
    };

    final dispatchResult = await _dispatchSignedWeb3Audit(
      uuid: btid,
      walletAddress: walletAddress,
      privateKeyHex: privateKeyHex,
      docType: 'BTID_ISSUED',
      metadata: metadata,
      timestamp: nowEpoch,
      idempotencyKey: idempotencyKey,
      outboxType: 'audit_credential',
      offlinePendingMessage: 'Audit kredensial server tertunda.',
    );

    final audit = AuditTransactionModel(
      auditRef: auditRef,
      txRef: btid,
      txHash: dispatchResult.txHash,
      actor: fullName,
      organisation: 'Bali Tourism Authority & Immigration',
      action: 'Credential issued',
      purpose: 'Identity onboarding',
      sharedAttributesCount: 0,
      status: 'Approved',
      timestamp: DateTime.now(),
      syncStatus: dispatchResult.syncStatus,
      serverId: dispatchResult.correlationId,
      anchorTxHash: dispatchResult.txHash,
      lastError: dispatchResult.lastError,
      actorWallet: walletAddress,
      actorRef: actorRef.actorRef,
      liveness: {
        'mode': AppConfig.effectiveLivenessMode.toUpperCase(),
        'verified': false,
      },
    );

    await _saveAuditCallback(audit);
    return audit;
  }
}
