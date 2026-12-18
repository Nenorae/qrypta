#!/usr/bin/env bash
# ==============================================================================
# tools/seed_staging.sh
# Staging Seed & Provisioning Script (Real On-Chain Mint & DB Merchant Seed)
# - Memverifikasi kontrak ERC-20 IDRT (GoldToken) di Hyperledger Besu
# - Melakukan minting saldo IDRT nyata ke wallet uji wisatawan
# - Mendaftarkan merchant konsorsium ke PostgreSQL ezsign.konsorsium_merchants
# ==============================================================================
set -euo pipefail

EZSIGN_DIR="${EZSIGN_DIR:-/home/ganen/ezsign-core}"
# Muat .env aman tanpa bash source (karena beberapa nilai seperti RATE_LIMIT_WINDOW memiliki spasi tanpa tanda kutip)
if [ -f "$EZSIGN_DIR/.env" ]; then
  eval "$(NODE_PATH="$EZSIGN_DIR/node_modules" node -e '
    const fs = require("fs");
    const dotenv = require("dotenv");
    const parsed = dotenv.parse(fs.readFileSync(process.argv[1], "utf8"));
    for (const [k, v] of Object.entries(parsed)) {
      if (/^[A-Z0-9_]+$/i.test(k) && !process.env[k]) {
        console.log(`export ${k}=${JSON.stringify(v)}`);
      }
    }
  ' "$EZSIGN_DIR/.env")"
fi

RPC_URL="${RPC_URL:-${BESU_RPC_URL:-http://127.0.0.1:8545}}"
MIDDLEWARE_API_URL="${MIDDLEWARE_API_URL:-http://127.0.0.1:3000/api/v1}"
CHAIN_ID="${CHAIN_ID:-${BESU_CHAIN_ID:-1337}}"
IDRT_CONTRACT_ADDRESS="${IDRT_CONTRACT_ADDRESS:-0x338F940F4231662Dd9a689DdC4691450de932Be5}"
DATABASE_URL="${DATABASE_URL:-postgres://postgres:qrypta@localhost:5432/qrypscan_db}"
DEPLOYER_PRIVATE_KEY="${DEPLOYER_PRIVATE_KEY:-8f2a55949038a9610f50fb23b5883af3b4ecb3c3bb792cbcefbd1542c692be63}"

TEST_TOURIST_WALLET="${TEST_TOURIST_WALLET:-0x959922bE3CAee4b8Cd9a407cc3ac1C251C2007B1}"
BAPENDA_TREASURY="${BAPENDA_TREASURY:-0x3565E871c841A8cE127B0e05Eb512a865F93845B}"
CAFE_MERCHANT_WALLET="${CAFE_MERCHANT_WALLET:-0x3311A9908f8718E237ADE73708ab59f212284be0}"
TOUR_MERCHANT_WALLET="${TOUR_MERCHANT_WALLET:-0x5520E5fF38a7C645BCf56b823e590d9a6C9cf141}"
MINT_WHOLE_AMOUNT="${MINT_WHOLE_AMOUNT:-5000000}"

EXTRA_WALLET=""
while [ $# -gt 0 ]; do
  case "$1" in
    --wallet)
      EXTRA_WALLET="${2:-}"
      shift 2
      ;;
    --amount)
      MINT_WHOLE_AMOUNT="${2:-5000000}"
      shift 2
      ;;
    *)
      shift
      ;;
  esac
done

echo "=================================================================="
echo "🌱 [SEED STAGING] Inisialisasi Ekosistem Nyata Qrypta × EzSign"
echo "  RPC Target   : $RPC_URL (Expected Chain ID: $CHAIN_ID)"
echo "  IDRT Contract: $IDRT_CONTRACT_ADDRESS"
echo "  Middleware   : $MIDDLEWARE_API_URL"
echo "=================================================================="

# 1. Health check Besu & Chain ID + Mint IDRT On-Chain
echo "1. Memverifikasi Besu, kontrak IDRT, dan melakukan minting on-chain..."
NODE_PATH="$EZSIGN_DIR/node_modules" \
  RPC_URL="$RPC_URL" \
  CHAIN_ID="$CHAIN_ID" \
  IDRT_CONTRACT_ADDRESS="$IDRT_CONTRACT_ADDRESS" \
  DEPLOYER_PRIVATE_KEY="$DEPLOYER_PRIVATE_KEY" \
  TEST_TOURIST_WALLET="$TEST_TOURIST_WALLET" \
  EXTRA_WALLET="$EXTRA_WALLET" \
  MINT_WHOLE_AMOUNT="$MINT_WHOLE_AMOUNT" \
  node -e '
const { ethers } = require("ethers");

(async () => {
  const rpcUrl = process.env.RPC_URL;
  const expectedChainId = Number(process.env.CHAIN_ID);
  const idrtAddr = process.env.IDRT_CONTRACT_ADDRESS;
  const pk = process.env.DEPLOYER_PRIVATE_KEY.startsWith("0x")
    ? process.env.DEPLOYER_PRIVATE_KEY
    : "0x" + process.env.DEPLOYER_PRIVATE_KEY;

  const provider = new ethers.JsonRpcProvider(rpcUrl);
  const net = await provider.getNetwork();
  if (Number(net.chainId) !== expectedChainId) {
    throw new Error(`Chain ID mismatch: node=${net.chainId}, expected=${expectedChainId}`);
  }
  const blockNum = await provider.getBlockNumber();
  console.log(`   ✅ Besu aktif: Chain ID=${net.chainId}, Block=#${blockNum}`);

  const code = await provider.getCode(idrtAddr);
  if (!code || code === "0x") {
    throw new Error(`Kontrak IDRT tidak ditemukan di alamat ${idrtAddr}`);
  }

  const abi = [
    "function name() view returns (string)",
    "function symbol() view returns (string)",
    "function decimals() view returns (uint8)",
    "function balanceOf(address) view returns (uint256)",
    "function mint(address to, uint256 amount) external"
  ];
  const signer = new ethers.Wallet(pk, provider);
  const idrt = new ethers.Contract(idrtAddr, abi, signer);
  const [name, symbol, decimals] = await Promise.all([idrt.name(), idrt.symbol(), idrt.decimals()]);
  console.log(`   ✅ Kontrak IDRT terverifikasi: ${name} (${symbol}, ${decimals} decimals)`);

  const targetWallets = [process.env.TEST_TOURIST_WALLET];
  if (process.env.EXTRA_WALLET) {
    targetWallets.push(process.env.EXTRA_WALLET);
  }

  const mintAmountWei = BigInt(process.env.MINT_WHOLE_AMOUNT) * (10n ** BigInt(decimals));
  for (const w of targetWallets) {
    const checksumW = ethers.getAddress(w);
    const before = await idrt.balanceOf(checksumW);
    if (before < mintAmountWei) {
      const tx = await idrt.mint(checksumW, mintAmountWei, { gasPrice: 0, gasLimit: 200000 });
      const rc = await tx.wait(1);
      if (rc.status !== 1) throw new Error(`Mint gagal untuk ${checksumW}`);
      const after = await idrt.balanceOf(checksumW);
      console.log(`   ✅ Minted ${process.env.MINT_WHOLE_AMOUNT} ${symbol} -> ${checksumW} (tx: ${tx.hash}, block: ${rc.blockNumber}, balance: ${ethers.formatUnits(after, decimals)} ${symbol})`);
    } else {
      console.log(`   ✅ Saldo ${checksumW} sudah mencukupi: ${ethers.formatUnits(before, decimals)} ${symbol}`);
    }
  }
})().catch((err) => {
  console.error("   ❌ Error on-chain seed:", err.message);
  process.exit(1);
});
'

# 2. Seed Consortium Merchants ke PostgreSQL
echo "2. Mendaftarkan Merchant Konsorsium ke PostgreSQL (ezsign.konsorsium_merchants)..."
NODE_PATH="$EZSIGN_DIR/node_modules" \
  DATABASE_URL="$DATABASE_URL" \
  CAFE_MERCHANT_WALLET="$CAFE_MERCHANT_WALLET" \
  TOUR_MERCHANT_WALLET="$TOUR_MERCHANT_WALLET" \
  node -e '
const { Pool } = require("pg");

(async () => {
  const pool = new Pool({ connectionString: process.env.DATABASE_URL });
  await pool.query(`
    CREATE SCHEMA IF NOT EXISTS ezsign;
    CREATE TABLE IF NOT EXISTS ezsign.konsorsium_merchants (
      id BIGSERIAL PRIMARY KEY,
      merchant_id VARCHAR(64) NOT NULL UNIQUE,
      nmid VARCHAR(64) NOT NULL UNIQUE,
      display_name VARCHAR(256) NOT NULL,
      wallet_address VARCHAR(42) NOT NULL,
      category VARCHAR(64) DEFAULT '\''retail'\'',
      verified BOOLEAN NOT NULL DEFAULT TRUE,
      fee_percentage NUMERIC(5,2) DEFAULT 0.00,
      fixed_fee INT DEFAULT 0,
      created_at TIMESTAMPTZ DEFAULT NOW(),
      updated_at TIMESTAMPTZ DEFAULT NOW()
    );
  `);

  const merchants = [
    ["MCH-3311", "ID1020000003311", "Bali Coffee House - Canggu", process.env.CAFE_MERCHANT_WALLET, "cafe", true, 0.0, 0],
    ["MCH-5520", "ID1020000005520", "Bali Adventure Tours", process.env.TOUR_MERCHANT_WALLET, "tour", true, 0.0, 0],
    ["MCH-1042", "ID1020000001042", "Bali Ocean Resort", "0x10427b328d54236354050b188c03508f7b7643e2", "hotel", true, 0.0, 0],
    ["MCH-2087", "ID1020000002087", "Island Drive Car Rental", "0x2089c97fe5b2f2757f58a8a9a2a92c42289c0911", "car", true, 0.0, 0],
    ["MCH-1043", "ID1020000001001", "Ubud Arts Woodcarving", process.env.CAFE_MERCHANT_WALLET, "art", true, 0.7, 0],
    ["MCH-4190", "ID1020000004190", "Bali Connect eSIM", "0x4190825f385c7d2350a58adfc0f7193d256db01b", "esim", true, 0.0, 0],
    ["MCH-1045", "ID1020000001045", "Bali Eco Expeditions", process.env.TOUR_MERCHANT_WALLET, "tour", true, 0.0, 0],
    ["MCH-1002", "ID1020000001002", "Seminyak French Bakery", process.env.CAFE_MERCHANT_WALLET, "cafe", true, 0.0, 0],
    ["MCH-1003", "ID1020000001003", "Sanur Beachside Cafe", process.env.CAFE_MERCHANT_WALLET, "cafe", true, 0.0, 0],
    ["MCH-2001", "ID1020000002001", "Echo Beach Seafood", process.env.CAFE_MERCHANT_WALLET, "restaurant", true, 0.0, 0],
    ["MCH-3001", "ID1020000003001", "Finns Beach Club", process.env.TOUR_MERCHANT_WALLET, "entertainment", true, 0.0, 2500],
    ["MCH-3002", "ID1020000003002", "Ayana Resort Spa", "0x10427b328d54236354050b188c03508f7b7643e2", "hotel", true, 0.7, 0]
  ];

  for (const m of merchants) {
    await pool.query(
      `INSERT INTO ezsign.konsorsium_merchants
        (merchant_id, nmid, display_name, wallet_address, category, verified, fee_percentage, fixed_fee)
       VALUES ($1, $2, $3, $4, $5, $6, $7, $8)
       ON CONFLICT (nmid) DO UPDATE SET
         merchant_id = EXCLUDED.merchant_id,
         display_name = EXCLUDED.display_name,
         wallet_address = EXCLUDED.wallet_address,
         category = EXCLUDED.category,
         verified = EXCLUDED.verified,
         fee_percentage = EXCLUDED.fee_percentage,
         fixed_fee = EXCLUDED.fixed_fee,
         updated_at = NOW();`,
      m
    );
  }
  const { rows } = await pool.query("SELECT COUNT(*)::int AS total FROM ezsign.konsorsium_merchants");
  console.log(`   ✅ ${merchants.length} merchant konsorsium berhasil di-upsert (Total di DB: ${rows[0].total}).`);
  await pool.end();
})().catch((err) => {
  console.error("   ❌ Error DB merchant seed:", err.message);
  process.exit(1);
});
'

# 3. Verifikasi via HTTP Resolver (jika middleware sudah menyala)
echo "3. Memeriksa endpoint resolver ($MIDDLEWARE_API_URL/merchants/resolve)..."
if curl -sf "${MIDDLEWARE_API_URL}/merchants/resolve?nmid=ID1020000003311" >/dev/null 2>&1; then
  echo "   ✅ Resolver API merespons HTTP 200 untuk NMID ID1020000003311."
else
  echo "   ℹ️  Middleware resolver belum aktif atau rute belum direstart (DB tetap sudah ter-seed)."
fi

echo "=================================================================="
echo "✅ [SEED STAGING SELESAI]"
echo "=================================================================="
