// lib/src/core/services/blockchain/web3_eip712_signer.dart

import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:qrypta/src/core/error/app_failure.dart';
import 'package:qrypta/src/core/error/network_exception_adapter.dart';
import 'package:qrypta/src/core/services/blockchain/dynamic_qr_crypto_service.dart';
import 'package:web3dart/crypto.dart';
import 'package:web3dart/web3dart.dart';

/// Hasil tantangan EIP-712 & tanda tangan 65-byte kanonikal dari dompet turis.
class Web3SignedChallengeResult {
  final String challengeId;
  final String nonce;
  final int expiryTimestamp;
  final String dataHash;
  final String userHash;
  final String guarantor;
  final String walletAddress;
  final String digest;
  final String signatureHex;

  const Web3SignedChallengeResult({
    required this.challengeId,
    required this.nonce,
    required this.expiryTimestamp,
    required this.dataHash,
    required this.userHash,
    required this.guarantor,
    required this.walletAddress,
    required this.digest,
    required this.signatureHex,
  });
}

/// Utilitas kriptografi EIP-712 & EIP-191 murni untuk klien Web3 Qrypta.
/// Menghitung domain separator & VerificationPayload persis seperti
/// `SignatureValidator.sol` pada smart contract `EzSignLoggingLogicV1`.
class Web3Eip712Signer {
  Web3Eip712Signer._();

  static final Uint8List _domainTypeHash = keccak256(
    Uint8List.fromList(
      utf8.encode(
        'EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)',
      ),
    ),
  );

  static final Uint8List _verificationTypeHash = keccak256(
    Uint8List.fromList(
      utf8.encode(
        'VerificationPayload(bytes32 userHash,bytes32 dataHash,uint256 nonce,uint256 expiryTimestamp,address guarantor)',
      ),
    ),
  );

  static Uint8List _encodeUint256(BigInt value) {
    if (value == BigInt.zero) {
      return Uint8List(32);
    }
    return padUint8ListTo32(unsignedIntToBytes(value));
  }

  static Uint8List _encodeAddress(String addressHex) {
    final clean = DynamicQrCryptoService.cleanHexKey(addressHex);
    final raw = hexToBytes(clean.substring(clean.length - 40));
    return padUint8ListTo32(raw);
  }

  static Uint8List _encodeBytes32(String hexStr) {
    final clean = DynamicQrCryptoService.cleanHexKey(hexStr);
    return padUint8ListTo32(hexToBytes(clean));
  }

  static Uint8List _concatBytes(List<Uint8List> parts) {
    final builder = BytesBuilder(copy: false);
    for (final p in parts) {
      builder.add(p);
    }
    return builder.toBytes();
  }

  /// Menghitung EIP-712 Typed Data Digest (\x19\x01 || domainSeparator || structHash)
  /// yang identik 100% dengan `EzSignLoggingLogicV1` & `SignatureValidator.sol`.
  static Uint8List computeVerificationDigest({
    required String contractName,
    required String contractVersion,
    required int chainId,
    required String verifyingContract,
    required String userHash,
    required String dataHash,
    required BigInt nonce,
    required BigInt expiryTimestamp,
    required String guarantor,
  }) {
    final nameHash = keccak256(Uint8List.fromList(utf8.encode(contractName)));
    final versionHash = keccak256(Uint8List.fromList(utf8.encode(contractVersion)));

    final domainSeparator = keccak256(
      _concatBytes([
        _domainTypeHash,
        nameHash,
        versionHash,
        _encodeUint256(BigInt.from(chainId)),
        _encodeAddress(verifyingContract),
      ]),
    );

    final structHash = keccak256(
      _concatBytes([
        _verificationTypeHash,
        _encodeBytes32(userHash),
        _encodeBytes32(dataHash),
        _encodeUint256(nonce),
        _encodeUint256(expiryTimestamp),
        _encodeAddress(guarantor),
      ]),
    );

    return keccak256(
      _concatBytes([
        Uint8List.fromList([0x19, 0x01]),
        domainSeparator,
        structHash,
      ]),
    );
  }

  /// Menandatangani digest 32-byte secara mentah (tanpa prefix personal_sign),
  /// menghasilkan signature ECDSA 65-byte low-s dengan v=27 atau v=28.
  static String signRawDigest({
    required String privateKeyHex,
    required Uint8List digest32,
  }) {
    if (digest32.length != 32) {
      throw const ValidationFailure('EIP-712 digest harus tepat 32 byte.');
    }
    final cleanKey = DynamicQrCryptoService.cleanHexKey(privateKeyHex);
    final ethKey = EthPrivateKey.fromHex(cleanKey);
    final MsgSignature sig = sign(digest32, ethKey.privateKey);
    final rBytes = padUint8ListTo32(unsignedIntToBytes(sig.r));
    final sBytes = padUint8ListTo32(unsignedIntToBytes(sig.s));
    final vByte = sig.v < 27 ? sig.v + 27 : sig.v;
    final serialized = _concatBytes([
      rBytes,
      sBytes,
      Uint8List.fromList([vByte]),
    ]);
    return '0x${bytesToHex(serialized)}';
  }

  /// Menandatangani pesan kanonikal EIP-191 (untuk outbox offline saat mode pesawat).
  static String signEip191Message({
    required String privateKeyHex,
    required String message,
  }) {
    final cleanKey = DynamicQrCryptoService.cleanHexKey(privateKeyHex);
    final ethKey = EthPrivateKey.fromHex(cleanKey);
    final sigBytes = ethKey.signPersonalMessageToUint8List(
      Uint8List.fromList(utf8.encode(message)),
    );
    return '0x${bytesToHex(sigBytes)}';
  }

  static Uri buildEndpointUri(String baseUrl, String path) {
    var base = baseUrl.trim();
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    final normalizedPath = path.startsWith('/') ? path : '/$path';
    return Uri.parse('$base$normalizedPath');
  }

  /// Meminta challenge EIP-712 dari `POST /api/v1/web3/challenge`, memverifikasi
  /// kesamaan digest di sisi klien, lalu menandatanganinya dengan `EthPrivateKey`.
  static Future<Web3SignedChallengeResult> requestAndSignChallenge({
    required http.Client httpClient,
    required String ezsignBaseUrl,
    required String privateKeyHex,
    required String uuid,
    required String walletAddress,
    required String docType,
    required Map<String, dynamic> metadata,
    required int timestamp,
  }) async {
    if (privateKeyHex.trim().isEmpty) {
      throw const ValidationFailure(
        'Private key Web3 wajib tersedia untuk menandatangani audit.',
      );
    }

    final cleanKey = DynamicQrCryptoService.cleanHexKey(privateKeyHex);
    final ethKey = EthPrivateKey.fromHex(cleanKey);
    final signerWallet = ethKey.address.hexEip55;

    final challengeUri = buildEndpointUri(ezsignBaseUrl, '/web3/challenge');
    final response = await httpClient
        .post(
          challengeUri,
          headers: const {
            'Content-Type': 'application/json',
            'Accept': 'application/json',
          },
          body: jsonEncode({
            'uuid': uuid,
            'walletAddress': walletAddress.isNotEmpty ? walletAddress : signerWallet,
            'docType': docType,
            'metadata': metadata,
            'timestamp': timestamp,
          }),
        )
        .timeout(const Duration(seconds: 6));

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw NetworkExceptionAdapter.fromHttpResponse(
        response.statusCode,
        response.body,
      );
    }

    final decoded = jsonDecode(response.body);
    final data = decoded is Map<String, dynamic>
        ? (decoded['data'] is Map<String, dynamic>
            ? decoded['data'] as Map<String, dynamic>
            : decoded)
        : null;

    if (data == null) {
      throw ServerRejected(
        'Respons challenge EIP-712 tidak valid.',
        response.statusCode,
        'INVALID_CHALLENGE',
      );
    }

    final challengeId = data['challengeId']?.toString() ?? '';
    final nonceStr = data['nonce']?.toString() ?? '';
    final expiryRaw = data['expiryTimestamp'];
    final expiryInt = expiryRaw is int
        ? expiryRaw
        : int.tryParse(expiryRaw?.toString() ?? '') ?? 0;
    final userHash = data['userHash']?.toString() ?? '';
    final dataHash = data['dataHash']?.toString() ?? '';
    final guarantor = data['guarantor']?.toString() ?? '';
    final domain = data['domain'] is Map<String, dynamic>
        ? data['domain'] as Map<String, dynamic>
        : <String, dynamic>{};
    final contractName = domain['name']?.toString() ??
        data['contractName']?.toString() ??
        'EzSignLogging';
    final contractVersion = domain['version']?.toString() ??
        data['contractVersion']?.toString() ??
        '1.0.0';
    final chainId = (domain['chainId'] is int
            ? domain['chainId'] as int
            : int.tryParse((domain['chainId'] ?? data['chainId'])?.toString() ?? '')) ??
        1337;
    final verifyingContract = domain['verifyingContract']?.toString() ??
        data['verifyingContract']?.toString() ??
        '';
    final serverDigest = data['digest']?.toString() ?? '';

    if (challengeId.isEmpty ||
        nonceStr.isEmpty ||
        expiryInt <= 0 ||
        userHash.isEmpty ||
        dataHash.isEmpty ||
        guarantor.isEmpty ||
        verifyingContract.isEmpty) {
      throw ServerRejected(
        'Parameter challenge EIP-712 dari server tidak lengkap.',
        response.statusCode,
        'INCOMPLETE_CHALLENGE',
      );
    }

    final computedDigest = computeVerificationDigest(
      contractName: contractName,
      contractVersion: contractVersion,
      chainId: chainId,
      verifyingContract: verifyingContract,
      userHash: userHash,
      dataHash: dataHash,
      nonce: BigInt.parse(nonceStr),
      expiryTimestamp: BigInt.from(expiryInt),
      guarantor: guarantor,
    );
    final computedDigestHex = '0x${bytesToHex(computedDigest)}';

    if (serverDigest.isNotEmpty &&
        serverDigest.toLowerCase() != computedDigestHex.toLowerCase()) {
      throw ServerRejected(
        'Digest EIP-712 server tidak cocok dengan perhitungan kriptografi lokal.',
        400,
        'DIGEST_MISMATCH',
      );
    }

    final sigHex = signRawDigest(
      privateKeyHex: privateKeyHex,
      digest32: computedDigest,
    );

    return Web3SignedChallengeResult(
      challengeId: challengeId,
      nonce: nonceStr,
      expiryTimestamp: expiryInt,
      dataHash: dataHash,
      userHash: userHash,
      guarantor: guarantor,
      walletAddress: walletAddress.isNotEmpty ? walletAddress : signerWallet,
      digest: computedDigestHex,
      signatureHex: sigHex,
    );
  }
}
