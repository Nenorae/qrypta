// lib/src/core/services/sync/startup_sync_coordinator.dart

import 'dart:async';
import 'dart:developer' as developer;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qrypta/src/core/data/models/actor_ref.dart';
import 'package:qrypta/src/core/data/models/audit_transaction_model.dart';
import 'package:qrypta/src/core/providers/foundation_providers.dart';
import 'package:qrypta/src/core/providers/realtime_providers.dart';
import 'package:qrypta/src/core/services/blockchain/audit_dispatcher_service.dart';
import 'package:qrypta/src/core/services/realtime/realtime_channel_service.dart';
import 'package:qrypta/src/core/transaction/state_machine/tx_intent.dart';
import 'package:qrypta/src/core/transaction/state_machine/tx_state.dart';
import 'package:qrypta/src/core/utils/qa_telemetry.dart';
import 'package:qrypta/src/features/authentication/presentation/providers/btid_provider.dart';
import 'package:qrypta/src/features/tokens/presentation/providers/token_provider.dart';
import 'package:qrypta/src/features/verification/logic/verification_controller.dart';

/// Koordinator pemulihan transaksi on-chain & sinkronisasi Outbox pada
/// startup aplikasi, transisi foreground (`AppLifecycleState.resumed`), dan
/// pemulihan konektivitas jaringan (P0 #2 & #4).
class StartupSyncCoordinator {
  final Ref _ref;
  static const String _logTag = 'StartupSyncCoordinator';
  bool _isRecovering = false;
  String? _lastError;

  String? get lastError => _lastError;

  StartupSyncCoordinator(this._ref);

  /// Menjalankan pemulihan intent transaksi tertunda serta memulai worker outbox periodik.
  /// Dirancang aman terhadap kondisi offline agar aplikasi selalu dapat terbuka.
  Future<List<TxIntent>> initializeOnStartup() async {
    final sw = Stopwatch()..start();
    _ref.read(outboxWorkerProvider).startPeriodicSync();
    final recovered = await recoverAndSyncTransactions();
    unawaited(flushOutboxAndSync());
    sw.stop();
    qaLog(
      'startup_sync',
      'ok',
      ms: sw.elapsedMilliseconds,
      meta: {'recoveredCount': recovered.length},
    );
    return recovered;
  }

  /// Memeriksa receipt transaksi yang masih `broadcasting`/`pending`/`timeout`
  /// dan menyelaraskan status yang pulih ke kredensial BTID, riwayat audit, dan saldo.
  Future<List<TxIntent>> recoverAndSyncTransactions() async {
    if (_isRecovering) return const [];
    _isRecovering = true;
    try {
      final recovery = _ref.read(txRecoveryServiceProvider);
      final recovered = await recovery.recoverUnresolvedIntents();
      await _syncRecoveredIntentsToState(recovered);
      return recovered;
    } on Object catch (e) {
      developer.log(
        'Pemulihan transaksi tertunda dilewati sementara: $e',
        name: _logTag,
      );
      return const [];
    } finally {
      _isRecovering = false;
    }
  }

  Future<void> _syncRecoveredIntentsToState(List<TxIntent> recovered) async {
    if (recovered.isEmpty) return;

    bool anyConfirmed = false;
    bool anyStateChanged = false;
    final auditStorage = _ref.read(auditStorageServiceProvider);

    for (final intent in recovered) {
      if (intent.state == TxState.confirmed) {
        anyConfirmed = true;
        anyStateChanged = true;

        if (intent.kind == 'levy') {
          final btidNotifier = _ref.read(btidCredentialProvider.notifier);
          await btidNotifier.loadCredential();
          final currentCred = _ref.read(btidCredentialProvider);
          if (currentCred != null && !currentCred.isLevyPaid) {
            await btidNotifier.updateLevyStatus(
              'paid',
              receiptRef: intent.ref,
              txHash: intent.txHash,
            );
          }
        }

        final existingAudit = await auditStorage.findAuditByTxRef(intent.ref);
        if (existingAudit == null &&
            intent.txHash != null &&
            intent.txHash!.isNotEmpty) {
          final isLevy = intent.kind == 'levy';
          final actorRef = ActorRef.fromWallet(walletAddress: intent.from);
          await auditStorage.saveAuditTransaction(
            AuditTransactionModel(
              auditRef: AuditDispatcherService.generateAuditRef(),
              txRef: intent.ref,
              txHash: intent.txHash,
              actor: actorRef.actorRef,
              organisation: isLevy
                  ? 'Bali Tourism Authority (Bapenda)'
                  : 'Qrypta Merchant Settlement',
              action: isLevy
                  ? 'Tourist Levy paid (Recovered on-chain)'
                  : 'QRIS Payment (Recovered on-chain)',
              purpose: isLevy ? 'Official Bali Tourist Levy' : 'Payment Settlement',
              sharedAttributesCount: 0,
              status: 'Paid',
              timestamp: intent.updatedAt,
              syncStatus: 'pending_sync',
              lastError:
                  'Transaksi on-chain pulih pasca-restart; riwayat lokal disinkronkan.',
              actorWallet: intent.from,
              actorRef: actorRef.actorRef,
            ),
          );
        }
      } else if (intent.state == TxState.failed ||
          intent.state == TxState.reverted ||
          intent.state == TxState.timeout) {
        anyStateChanged = true;
      }
    }

    if (anyStateChanged) {
      try {
        await _ref.read(verificationControllerProvider.notifier).loadAuditHistory();
      } on Object catch (e) {
        _lastError = e.toString();
        developer.log('Penyegaran audit history pasca-recovery gagal aman: $e', name: _logTag);
      }
    }

    if (anyConfirmed) {
      try {
        await _ref.read(tokenNotifierProvider.notifier).fetchUserTokens();
      } on Object catch (e) {
        _lastError = e.toString();
        developer.log('Penyegaran saldo token pasca-recovery gagal aman: $e', name: _logTag);
      }
    }
  }

  /// Memproses item Outbox yang jatuh tempo dan menyegarkan riwayat audit UI bila ada yang terkirim.
  Future<int> flushOutboxAndSync() async {
    try {
      final processed = await _ref.read(outboxWorkerProvider).processPendingQueue();
      if (processed > 0) {
        await _ref.read(verificationControllerProvider.notifier).loadAuditHistory();
      }
      return processed;
    } on Object catch (e) {
      developer.log('Flush outbox gagal aman: $e', name: _logTag);
      return 0;
    }
  }

  /// Dipanggil saat aplikasi kembali ke foreground (`AppLifecycleState.resumed`).
  Future<void> onAppResumed() async {
    await flushOutboxAndSync();
    await recoverAndSyncTransactions();

    final cred = _ref.read(btidCredentialProvider);
    if (cred != null && cred.walletAddress.isNotEmpty) {
      final realtime = _ref.read(realtimeChannelServiceProvider);
      if (realtime.status == RealtimeConnectionStatus.connected) {
        unawaited(realtime.syncMissedRequests(walletAddress: cred.walletAddress));
      } else {
        unawaited(
          realtime.connect(
            walletAddress: cred.walletAddress,
            btid: cred.btidNumber,
          ),
        );
      }
    }
  }

  /// Dipanggil saat konektivitas jaringan kembali sehat dari kondisi offline/degraded.
  Future<void> onNetworkRecovered({
    required bool rpcHealthy,
    required bool ezsignHealthy,
  }) async {
    qaLog(
      'network_recovered',
      'triggered',
      meta: {'rpcHealthy': rpcHealthy, 'ezsignHealthy': ezsignHealthy},
    );
    if (ezsignHealthy) {
      await flushOutboxAndSync();
    }
    if (rpcHealthy) {
      await recoverAndSyncTransactions();
    }
  }
}

final startupSyncCoordinatorProvider = Provider<StartupSyncCoordinator>((ref) {
  return StartupSyncCoordinator(ref);
});
