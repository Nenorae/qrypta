// lib/src/core/providers/foundation_providers.dart

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:qrypta/src/core/config/app_config.dart';
import 'package:qrypta/src/core/outbox/outbox_repository.dart';
import 'package:qrypta/src/core/outbox/outbox_worker.dart';
import 'package:qrypta/src/core/services/audit/audit_migration_service.dart';
import 'package:qrypta/src/core/services/blockchain/audit_storage_service.dart';
import 'package:qrypta/src/core/services/blockchain/blockchain_service.dart';
import 'package:qrypta/src/core/transaction/state_machine/tx_intent_repository.dart';
import 'package:qrypta/src/core/transaction/state_machine/tx_recovery_service.dart';

/// Provider untuk repository penyimpanan intent transaksi.
final txIntentRepositoryProvider = Provider<TxIntentRepository>((ref) {
  return TxIntentRepository();
});

/// Provider untuk service pemulihan transaksi on-chain terputus (terhubung ke Web3Client).
final txRecoveryServiceProvider = Provider<TxRecoveryService>((ref) {
  final repo = ref.watch(txIntentRepositoryProvider);
  final blockchainService = ref.watch(blockchainServiceProvider);
  return TxRecoveryService(
    repository: repo,
    web3Client: blockchainService.client,
  );
});

/// Provider untuk repository penyimpanan lokal audit transaksi.
final auditStorageServiceProvider = Provider<AuditStorageService>((ref) {
  return AuditStorageService();
});

/// Provider untuk repository antrean Outbox.
final outboxRepositoryProvider = Provider<OutboxRepository>((ref) {
  return OutboxRepository();
});

/// Provider untuk background worker pengiriman outbox.
final outboxWorkerProvider = Provider<OutboxWorker>((ref) {
  final repo = ref.watch(outboxRepositoryProvider);
  final auditStorage = ref.watch(auditStorageServiceProvider);
  final client = http.Client();
  final worker = OutboxWorker(
    repository: repo,
    client: client,
    baseUrl: AppConfig.ezsignUrl,
    onItemSynced: (item, responsePayload) async {
      final metadata = item.payload['metadata'];
      final metaMap = metadata is Map ? Map<String, dynamic>.from(metadata) : null;
      final auditRef = metaMap?['auditRef']?.toString();
      final txRef = metaMap?['record']?.toString() ?? item.payload['uuid']?.toString();
      final serverId = responsePayload?['correlation_id']?.toString();
      final dataField = responsePayload?['data'];
      final rawTx = (dataField is Map ? dataField['txHash'] : responsePayload?['txHash'])?.toString();
      final anchorTxHash = (rawTx != null && rawTx.startsWith('0x')) ? rawTx : null;

      await auditStorage.markAuditSyncedByOutbox(
        auditRef: auditRef,
        txRef: txRef,
        serverId: serverId,
        anchorTxHash: anchorTxHash,
      );
    },
  );
  ref.onDispose(() {
    worker.dispose();
    client.close();
  });
  return worker;
});

/// Provider untuk migrasi database audit ke status otoritatif.
final auditMigrationServiceProvider = Provider<AuditMigrationService>((ref) {
  return AuditMigrationService();
});
