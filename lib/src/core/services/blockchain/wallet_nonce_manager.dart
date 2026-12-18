// lib/src/core/services/blockchain/wallet_nonce_manager.dart

import 'dart:async';
import 'dart:developer' as developer;
import 'package:qrypta/src/core/utils/qa_telemetry.dart';
import 'package:web3dart/web3dart.dart';

/// Mengelola serialisasi antrean transaksi dan alokasi nonce lokal per dompet EVM.
///
/// Mencegah race condition `nonce too low` saat pengguna melakukan beberapa
/// transaksi beruntun dengan cepat sebelum blok QBFT Besu berikutnya ditambang.
class WalletNonceManager {
  static const String _logTag = 'WalletNonceManager';

  final Map<String, Future<void>> _locks = {};
  final Map<String, int> _nextNonceByAddress = {};

  /// Menjalankan [action] secara berurutan per alamat [sender] dengan nonce
  /// aman dari `max(eth_getTransactionCount(..., pending), localNextNonce)`.
  Future<T> runWithNonce<T>({
    required Web3Client client,
    required EthereumAddress sender,
    required Future<T> Function(int nonce) action,
  }) async {
    final key = sender.hex.toLowerCase();
    final previous = _locks[key] ?? Future<void>.value();
    final turnCompleter = Completer<void>();
    _locks[key] = previous.catchError((Object _) {}).whenComplete(() => turnCompleter.future);

    await previous.catchError((Object _) {});
    try {
      final rpcPendingNonce = await client.getTransactionCount(
        sender,
        atBlock: const BlockNum.pending(),
      );
      final localNext = _nextNonceByAddress[key];
      final assignedNonce =
          (localNext != null && localNext > rpcPendingNonce) ? localNext : rpcPendingNonce;

      try {
        final result = await action(assignedNonce);
        _nextNonceByAddress[key] = assignedNonce + 1;
        qaLog(
          'wallet_nonce',
          'assigned',
          meta: {'nonce': assignedNonce, 'rpcPending': rpcPendingNonce},
        );
        return result;
      } on Object catch (e) {
        if (_isNonceTooLowError(e)) {
          developer.log(
            'Terdeteksi nonce too low untuk $key (nonce=$assignedNonce). Menyinkronkan ulang dari node...',
            name: _logTag,
          );
          _nextNonceByAddress.remove(key);
          final refreshedNonce = await client.getTransactionCount(
            sender,
            atBlock: const BlockNum.pending(),
          );
          final retryResult = await action(refreshedNonce);
          _nextNonceByAddress[key] = refreshedNonce + 1;
          qaLog(
            'wallet_nonce',
            'resync_retry',
            meta: {'previousNonce': assignedNonce, 'refreshedNonce': refreshedNonce},
          );
          return retryResult;
        }
        rethrow;
      }
    } finally {
      if (!turnCompleter.isCompleted) {
        turnCompleter.complete();
      }
      if (identical(_locks[key], turnCompleter.future)) {
        _locks.remove(key);
      }
    }
  }

  /// Menghapus cache nonce lokal untuk [sender] (mis. setelah reset/recovery).
  void resetForAddress(EthereumAddress sender) {
    _nextNonceByAddress.remove(sender.hex.toLowerCase());
  }

  static bool _isNonceTooLowError(Object error) {
    final lower = error.toString().toLowerCase();
    return lower.contains('nonce too low') ||
        lower.contains('already known') ||
        lower.contains('replacement transaction underpriced');
  }
}
