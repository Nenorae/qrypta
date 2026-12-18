#!/usr/bin/env node
/**
 * tools/verify_web3_signature.js
 *
 * Oracle Kriptografi Independen (E22 — Qrypta × EzSign Core):
 * Memverifikasi transaksi `recordVerification` di Hyperledger Besu dengan:
 *  1. Mengambil receipt & transaksi via JSON-RPC publik/eksternal.
 *  2. Memastikan status transaksi `0x1` dan target kontrak adalah EzSignLoggingProxy.
 *  3. Mendekode calldata `recordVerification(payload, clientSignature, guarantorSignature)`.
 *  4. Menghitung ulang EIP-712 digest (`EzSignLogging` v1.0.0) dan memulihkan alamat signer
 *     (`ecrecover`) untuk `clientSignature` dan `guarantorSignature`.
 *  5. Memastikan `recoveredClient` bukan dompet virtual Web2 (`ezsign:web2:client:...`)
 *     dan cocok dengan `--wallet <alamat_wallet_hp>` bila disertakan.
 *
 * Pemakaian:
 *   node tools/verify_web3_signature.js --tx <txHash> [--wallet <0x...>] [--rpc <url>] [--proxy <0x...>] [--chain-id <1337>] [--json]
 *   node tools/verify_web3_signature.js <txHash> [walletAddress] [rpcUrl]
 */

'use strict';

const path = require('node:path');

function loadEthers() {
  try {
    return require('ethers');
  } catch {
    const candidates = [
      process.env.EZSIGN_CORE_DIR
        ? path.join(process.env.EZSIGN_CORE_DIR, 'node_modules', 'ethers')
        : null,
      path.resolve(__dirname, '../../ezsign-core/node_modules/ethers'),
      '/home/ganen/ezsign-core/node_modules/ethers'
    ].filter(Boolean);

    for (const candidate of candidates) {
      try {
        return require(candidate);
      } catch {
        // try next candidate
      }
    }
    throw new Error(
      'Modul "ethers" tidak ditemukan. Jalankan dengan NODE_PATH=/home/ganen/ezsign-core/node_modules atau pasang ethers.'
    );
  }
}

const { ethers } = loadEthers();

const DEFAULT_RPC_URL = process.env.RPC_URL || process.env.EXTERNAL_RPC_URL || 'https://besu.nenorae.my.id';
const DEFAULT_PROXY_ADDRESS =
  process.env.SMART_CONTRACT_ADDRESS ||
  process.env.EZSIGN_PROXY_ADDRESS ||
  '0x2E1f232a9439C3D459FcEca0BeEf13acc8259Dd8';
const DEFAULT_CHAIN_ID = Number(process.env.CHAIN_ID || process.env.BESU_CHAIN_ID || 1337);
const DEFAULT_CONTRACT_NAME = process.env.CONTRACT_NAME || 'EzSignLogging';
const DEFAULT_CONTRACT_VERSION = process.env.CONTRACT_VERSION || '1.0.0';

const DOMAIN_TYPEHASH = ethers.keccak256(
  ethers.toUtf8Bytes('EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)')
);
const VERIFICATION_TYPEHASH = ethers.keccak256(
  ethers.toUtf8Bytes(
    'VerificationPayload(bytes32 userHash,bytes32 dataHash,uint256 nonce,uint256 expiryTimestamp,address guarantor)'
  )
);

const CONTRACT_ABI = [
  'function recordVerification((bytes32 userHash, bytes32 dataHash, uint256 nonce, uint256 expiryTimestamp, address guarantor) payload, bytes clientSignature, bytes guarantorSignature) external returns (bytes32 auditId)',
  'event LogSaved(bytes32 indexed auditId, bytes32 indexed userHash, bytes32 dataHash, address indexed guarantor, uint256 nonce, uint64 timestamp, string contractVersion)'
];
const CONTRACT_IFACE = new ethers.Interface(CONTRACT_ABI);

function parseArgs(argv) {
  const opts = { positional: [] };
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i];
    if (arg.startsWith('--')) {
      const key = arg.slice(2);
      if (key === 'json' || key === 'help') {
        opts[key] = true;
      } else if (i + 1 < argv.length && !argv[i + 1].startsWith('--')) {
        opts[key] = argv[++i];
      } else {
        opts[key] = 'true';
      }
    } else {
      opts.positional.push(arg);
    }
  }
  return opts;
}

function computeDomainSeparator(domain) {
  return ethers.keccak256(
    ethers.AbiCoder.defaultAbiCoder().encode(
      ['bytes32', 'bytes32', 'bytes32', 'uint256', 'address'],
      [
        DOMAIN_TYPEHASH,
        ethers.keccak256(ethers.toUtf8Bytes(String(domain.name))),
        ethers.keccak256(ethers.toUtf8Bytes(String(domain.version))),
        BigInt(domain.chainId),
        ethers.getAddress(domain.verifyingContract)
      ]
    )
  );
}

function computeVerificationDigest(domain, payload) {
  const domainSep = computeDomainSeparator(domain);
  const structHash = ethers.keccak256(
    ethers.AbiCoder.defaultAbiCoder().encode(
      ['bytes32', 'bytes32', 'bytes32', 'uint256', 'uint256', 'address'],
      [
        VERIFICATION_TYPEHASH,
        payload.userHash,
        payload.dataHash,
        BigInt(payload.nonce),
        BigInt(payload.expiryTimestamp),
        ethers.getAddress(payload.guarantor)
      ]
    )
  );
  return ethers.keccak256(
    ethers.solidityPacked(['string', 'bytes32', 'bytes32'], ['\x19\x01', domainSep, structHash])
  );
}

function decodeRecordVerificationCalldata(inputData, domain) {
  const decoded = CONTRACT_IFACE.decodeFunctionData('recordVerification', inputData);
  const payloadTuple = decoded[0];
  const clientSignature = decoded[1];
  const guarantorSignature = decoded[2];

  const payload = {
    userHash: payloadTuple.userHash ?? payloadTuple[0],
    dataHash: payloadTuple.dataHash ?? payloadTuple[1],
    nonce: (payloadTuple.nonce ?? payloadTuple[2]).toString(),
    expiryTimestamp: Number(payloadTuple.expiryTimestamp ?? payloadTuple[3]),
    guarantor: ethers.getAddress(payloadTuple.guarantor ?? payloadTuple[4])
  };

  const digest = computeVerificationDigest(domain, payload);
  const recoveredClient = ethers.getAddress(ethers.recoverAddress(digest, clientSignature));
  const recoveredGuarantor = ethers.getAddress(ethers.recoverAddress(digest, guarantorSignature));
  const web2VirtualSeed = ethers.keccak256(
    ethers.toUtf8Bytes(`ezsign:web2:client:${payload.userHash}`)
  );
  const web2VirtualWallet = ethers.getAddress(new ethers.Wallet(web2VirtualSeed).address);

  return {
    payload,
    clientSignature,
    guarantorSignature,
    digest,
    recoveredClient,
    recoveredGuarantor,
    web2VirtualWallet
  };
}

async function rpcCall(rpcUrl, method, params) {
  const res = await fetch(rpcUrl, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ jsonrpc: '2.0', id: Date.now(), method, params })
  });
  if (!res.ok) {
    throw new Error(`RPC HTTP ${res.status}: ${await res.text()}`);
  }
  const json = await res.json();
  if (json.error) {
    throw new Error(`RPC ${method} error: ${json.error.message || JSON.stringify(json.error)}`);
  }
  return json.result;
}

function parseLogSavedEvents(logs) {
  const events = [];
  for (const log of logs || []) {
    try {
      const parsed = CONTRACT_IFACE.parseLog({
        topics: log.topics,
        data: log.data
      });
      if (parsed && parsed.name === 'LogSaved') {
        events.push({
          auditId: parsed.args.auditId ?? parsed.args[0],
          userHash: parsed.args.userHash ?? parsed.args[1],
          dataHash: parsed.args.dataHash ?? parsed.args[2],
          guarantor: ethers.getAddress(parsed.args.guarantor ?? parsed.args[3]),
          nonce: (parsed.args.nonce ?? parsed.args[4]).toString(),
          timestamp: Number(parsed.args.timestamp ?? parsed.args[5]),
          contractVersion: parsed.args.contractVersion ?? parsed.args[6]
        });
      }
    } catch {
      // Ignore unrelated logs
    }
  }
  return events;
}

function printUsage() {
  console.log(`Usage:
  node tools/verify_web3_signature.js --tx <txHash> [--wallet <0x...>] [--rpc <url>] [--proxy <0x...>] [--chain-id <1337>] [--guarantor <0x...>] [--json]
  node tools/verify_web3_signature.js <txHash> [walletAddress] [rpcUrl]`);
}

async function verifyWeb3Transaction({
  txHash,
  expectedWallet = null,
  expectedGuarantor = null,
  rpcUrl = DEFAULT_RPC_URL,
  proxyAddress = DEFAULT_PROXY_ADDRESS,
  chainId = DEFAULT_CHAIN_ID,
  contractName = DEFAULT_CONTRACT_NAME,
  contractVersion = DEFAULT_CONTRACT_VERSION
}) {
  if (!/^0x[0-9a-fA-F]{64}$/.test(String(txHash || ''))) {
    throw new Error(`txHash tidak valid: "${txHash}"`);
  }

  const normalizedProxy = ethers.getAddress(proxyAddress);
  const normalizedExpectedWallet = expectedWallet ? ethers.getAddress(expectedWallet) : null;
  const normalizedExpectedGuarantor = expectedGuarantor ? ethers.getAddress(expectedGuarantor) : null;

  const [chainHex, receipt, tx] = await Promise.all([
    rpcCall(rpcUrl, 'eth_chainId', []),
    rpcCall(rpcUrl, 'eth_getTransactionReceipt', [txHash]),
    rpcCall(rpcUrl, 'eth_getTransactionByHash', [txHash])
  ]);

  const actualChainId = Number(BigInt(chainHex));
  if (actualChainId !== Number(chainId)) {
    throw new Error(`Chain ID mismatch: node=${actualChainId}, expected=${chainId}`);
  }
  if (!receipt || !tx) {
    throw new Error(`Transaksi ${txHash} belum ditemukan / belum di-mine di RPC ${rpcUrl}.`);
  }
  if (String(receipt.status).toLowerCase() !== '0x1') {
    throw new Error(`Transaksi ${txHash} gagal on-chain (receipt.status=${receipt.status}).`);
  }
  if (!tx.to || ethers.getAddress(tx.to) !== normalizedProxy) {
    throw new Error(
      `Target kontrak bukan EzSignLoggingProxy (${normalizedProxy}): actual=${tx.to}`
    );
  }

  const domain = {
    name: contractName,
    version: contractVersion,
    chainId: Number(chainId),
    verifyingContract: normalizedProxy
  };

  const decoded = decodeRecordVerificationCalldata(tx.input, domain);
  const logEvents = parseLogSavedEvents(receipt.logs);

  const checks = {
    receiptSuccess: receipt.status === '0x1',
    proxyTargetMatched: ethers.getAddress(tx.to) === normalizedProxy,
    guarantorMatchesPayload:
      decoded.recoveredGuarantor.toLowerCase() === decoded.payload.guarantor.toLowerCase(),
    guarantorMatchesExpected: normalizedExpectedGuarantor
      ? decoded.recoveredGuarantor.toLowerCase() === normalizedExpectedGuarantor.toLowerCase()
      : true,
    clientNonZero: decoded.recoveredClient !== ethers.ZeroAddress,
    notWeb2VirtualFallback:
      decoded.recoveredClient.toLowerCase() !== decoded.web2VirtualWallet.toLowerCase(),
    clientMatchesExpectedWallet: normalizedExpectedWallet
      ? decoded.recoveredClient.toLowerCase() === normalizedExpectedWallet.toLowerCase()
      : true,
    logSavedEventPresent: logEvents.length > 0,
    logSavedMatchesCalldata: logEvents.some(
      (ev) =>
        ev.userHash.toLowerCase() === decoded.payload.userHash.toLowerCase() &&
        ev.dataHash.toLowerCase() === decoded.payload.dataHash.toLowerCase() &&
        ev.nonce === decoded.payload.nonce
    )
  };

  const allPassed = Object.values(checks).every(Boolean);

  return {
    passed: allPassed,
    rpcUrl,
    chainId: actualChainId,
    txHash,
    blockNumber: Number(BigInt(receipt.blockNumber)),
    txFrom: ethers.getAddress(tx.from),
    txTo: ethers.getAddress(tx.to),
    domain,
    payload: decoded.payload,
    digest: decoded.digest,
    recoveredClient: decoded.recoveredClient,
    recoveredGuarantor: decoded.recoveredGuarantor,
    web2VirtualWallet: decoded.web2VirtualWallet,
    expectedWallet: normalizedExpectedWallet,
    logSavedEvents: logEvents,
    checks
  };
}

async function main() {
  const opts = parseArgs(process.argv.slice(2));
  if (opts.help) {
    printUsage();
    process.exit(0);
  }

  const txHash = opts.tx || opts.positional[0];
  if (!txHash) {
    printUsage();
    process.exit(1);
  }

  const expectedWallet = opts.wallet || opts.positional[1] || null;
  const rpcUrl = opts.rpc || opts.positional[2] || DEFAULT_RPC_URL;
  const proxyAddress = opts.proxy || DEFAULT_PROXY_ADDRESS;
  const chainId = Number(opts['chain-id'] || DEFAULT_CHAIN_ID);
  const expectedGuarantor = opts.guarantor || null;

  const result = await verifyWeb3Transaction({
    txHash,
    expectedWallet,
    expectedGuarantor,
    rpcUrl,
    proxyAddress,
    chainId
  });

  if (opts.json) {
    console.log(JSON.stringify(result, null, 2));
  } else {
    console.log('==================================================================');
    console.log('🔐 [VERIFY WEB3 SIGNATURE] Oracle Kriptografi EIP-712 On-Chain');
    console.log(`  RPC URL          : ${result.rpcUrl} (chainId=${result.chainId})`);
    console.log(`  TX Hash          : ${result.txHash}`);
    console.log(`  Block            : #${result.blockNumber}`);
    console.log(`  Proxy Contract   : ${result.txTo}`);
    console.log(`  EIP-712 Digest   : ${result.digest}`);
    console.log(`  User Hash        : ${result.payload.userHash}`);
    console.log(`  Data Hash        : ${result.payload.dataHash}`);
    console.log(`  Nonce / Expiry   : ${result.payload.nonce} / ${result.payload.expiryTimestamp}`);
    console.log(`  Recovered Client : ${result.recoveredClient}`);
    console.log(`  Web2 Virtual Ref : ${result.web2VirtualWallet}`);
    console.log(`  Recovered Guar.  : ${result.recoveredGuarantor}`);
    if (result.expectedWallet) {
      console.log(`  Expected Wallet  : ${result.expectedWallet}`);
    }
    console.log('------------------------------------------------------------------');
    for (const [k, v] of Object.entries(result.checks)) {
      console.log(`  ${v ? '✅ PASS' : '❌ FAIL'} ${k}`);
    }
    console.log('==================================================================');
    if (result.passed) {
      console.log('✅ [WEB3 SIGNATURE VALID] Signature calldata terbukti berasal dari wallet klien Web3 asli.');
    } else {
      console.log('❌ [WEB3 SIGNATURE INVALID] Verifikasi kriptografis gagal.');
    }
  }

  process.exit(result.passed ? 0 : 1);
}

if (require.main === module) {
  main().catch((err) => {
    console.error(`❌ [VERIFY WEB3 ERROR] ${err.message}`);
    process.exit(1);
  });
}

module.exports = {
  CONTRACT_ABI,
  CONTRACT_IFACE,
  computeDomainSeparator,
  computeVerificationDigest,
  decodeRecordVerificationCalldata,
  parseLogSavedEvents,
  verifyWeb3Transaction
};
