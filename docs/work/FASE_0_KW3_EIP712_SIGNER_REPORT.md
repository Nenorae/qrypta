# LAPORAN REKAP KERJA: FASE 0 (`K-W3` — PENANDATANGANAN EIP-712/EIP-191 NYATA, ELIMINASI `'0x'`, & PENYELARASAN `IDRT` / CLOUDFLARE)

**Proyek:** Qrypta & Bali Tourist ID (`ezsign-core` × `qrypta`)  
**Rujukan Rencana Lintas Proyek:** `/home/ganen/ezsign-core/docs/rekap_dokumentasi_teknis/RENCANA_KERJA_DOKUMENTASI_TEKNIS_LINTAS_PROYEK.md` (`W-DOC-3`)  
**Rujukan Bukti Fase 0:** `/home/ganen/ezsign-core/docs/rekap_pengujian_brutal/REKAP_KERJA_FASE_0_PENGUJIAN_BRUTAL.md`  
**Branch Kerja:** `fix/real-behavior` *(perubahan belum di-commit pada working tree per 2026-12-16)*  
**Tanggal Implementasi Kode & Verifikasi Ulang:** `2026-12-10` – `2026-12-11` *(verifikasi dokumen & eksekusi ulang suite `2026-12-16`)*  
**Status:** ✅ **SELESAI PADA L0 / L1 / STAGING SEED (Zero Fake-Pass) · ⏭️ MENUNGGU FASE 3 & UJI FISIK L4**

---

## 1. Ringkasan Eksekutif

Pekerjaan **Fase 0 (`K-W3` — Keputusan Opsi A: Two-Step Challenge–Sign EIP-712 + EIP-191 Offline Attestation)** menutup seluruh celah tanda tangan dummy (`'0x'` dan `'0x0'`) pada sisi klien Flutter `qrypta`, menyelaraskan alamat kontrak token `GoldToken` (`IDRT`) serta `CHAIN_ID: 1337` lintas environment, memperbarui simulator merchant & skrip seed staging, dan menambahkan konfigurasi eksternal Cloudflare (`env/external_test.json` → `*.nenorae.my.id`).

Ringkasan cakupan berkas yang diverifikasi langsung di `/home/ganen/qrypta`:
- **1 berkas inti baru (tracked candidate):** [`lib/src/core/services/blockchain/web3_eip712_signer.dart`](../../lib/src/core/services/blockchain/web3_eip712_signer.dart)
- **1 berkas environment eksternal baru (gitignored oleh `env/*.json`):** `env/external_test.json`
- **19 berkas termodifikasi di git working tree (`fix/real-behavior`):**
  - 6 berkas aplikasi `lib/` (`audit_dispatcher_service.dart`, `verification_transaction_service.dart`, `btid_issued_screen.dart`, `payment_controller.dart`, `consent_request_screen.dart`, `privacy_audit_screen.dart`)
  - 3 berkas infrastruktur & env (`docker-compose.staging.yml`, `env/dev.example.json`, `env/staging.example.json`)
  - 2 berkas tooling (`tools/merchant_sim/merchant_sim.dart`, `tools/seed_staging.sh`)
  - 8 berkas unit test (`milestone2_test.dart` s.d. `milestone6_test.dart`, `phase4_consent_audit_test.dart`, `phase7_merchant_handshake_test.dart`, `phase9_liveness_simulation_test.dart`)

---

## 2. Arsitektur Implementasi Kriptografi `Web3Eip712Signer`

Berkas [`lib/src/core/services/blockchain/web3_eip712_signer.dart`](../../lib/src/core/services/blockchain/web3_eip712_signer.dart) mengimplementasikan protokol tanda tangan kriptografis Web3 murni yang selaras 100% dengan `SignatureValidator.sol` dan `EzSignLoggingLogicV1.sol` (`EzSignLogging` v`1.0.0`, `chainId: 1337`):

1. **Konstanta TypeHash EIP-712 Kanonikal:**
   - `_domainTypeHash = keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)")`
   - `_verificationTypeHash = keccak256("VerificationPayload(bytes32 userHash,bytes32 dataHash,uint256 nonce,uint256 expiryTimestamp,address guarantor)")`
2. **`computeVerificationDigest(...)`:**
   - Menghitung `domainSeparator` dan `structHash` lalu menghasilkan digest 32-byte `\x19\x01 || domainSeparator || structHash`.
3. **`signRawDigest({ privateKeyHex, digest32 })`:**
   - Memvalidasi panjang digest tepat 32 byte (`ValidationFailure` bila salah), menandatangani raw digest dengan `EthPrivateKey.fromHex` (tanpa prefix `personal_sign`), menormalkan komponen `vByte` ke `{27, 28}`, dan mengembalikan string hex 65-byte (`0x` + 130 char).
4. **`signEip191Message({ privateKeyHex, message })`:**
   - Menghasilkan tanda tangan `eth_sign` / `personal_sign` menggunakan `ethKey.signPersonalMessageToUint8List` untuk atestasi outbox offline saat perangkat kehilangan konektivitas.
5. **`requestAndSignChallenge(...)` (`Two-Step Challenge–Sign`):**
   - Mewajibkan `privateKeyHex` non-kosong (`ValidationFailure`).
   - Mengirim `POST <ezsignBaseUrl>/web3/challenge` (`timeout: 6s`) membawa `uuid`, `walletAddress`, `docType`, `metadata`, dan `timestamp`.
   - Memvalidasi kelengkapan `challengeId`, `nonce`, `expiryTimestamp`, `userHash`, `dataHash`, `guarantor`, dan `verifyingContract`.
   - Menghitung ulang `computedDigest` secara lokal di sisi klien dan membandingkannya dengan `serverDigest` — melempar `ServerRejected(..., 400, 'DIGEST_MISMATCH')` bila tidak cocok (pencegahan manipulasi challenge).
   - Menandatangani `computedDigest` via `signRawDigest` dan mengembalikan `Web3SignedChallengeResult`.

---

## 3. Eliminasi Seluruh Fallback `'0x'` / `'0x0'` di Layanan & UI

| Berkas | Perubahan Kriptografis & Anti-Fallback |
| :--- | :--- |
| **`lib/src/core/services/blockchain/audit_dispatcher_service.dart`** | Menambahkan helper `_dispatchSignedWeb3Audit(...)` (menggantikan `'signature': '0x'` pada `recordLevyPaymentAudit`, `recordQrisPaymentAudit`, dan `recordCredentialIssuedAudit`). Online memanggil `Web3Eip712Signer.requestAndSignChallenge` lalu `POST /verify-identity` dengan `Idempotency-Key` dan metadata challenge (`challengeId`, `nonce`, `expiryTimestamp`, `dataHash`). Kegagalan server `400/401/403/422` (`ServerRejected`) maupun `ValidationFailure` **dilempar ulang (*rethrow*)** tanpa disamarkan ke outbox. Kegagalan jaringan/5xx masuk ke `OutboxRepository` dengan endpoint `/web3/verify-eip191` bertanda tangan `Web3Eip712Signer.signEip191Message`. |
| **`lib/src/core/services/blockchain/verification_transaction_service.dart`** | Memperbarui `signAndSubmitConsent`, `revokeMerchantAccess`, serta wrapper `recordLevyPaymentAudit`, `recordQrisPaymentAudit`, dan `recordCredentialIssuedAudit` agar mewajibkan `privateKeyHex` dan menjalankan alur EIP-712 Challenge–Sign + fallback outbox EIP-191 (`/web3/verify-eip191`). Menghapus seluruh string dummy `'0x'` dan melempar ulang error 4xx `ServerRejected`. |
| **`lib/src/features/authentication/presentation/screens/btid_issued_screen.dart`** | Meneruskan `privateKeyHex: privateKey` ke `recordCredentialIssuedAudit(...)`. |
| **`lib/src/features/transaction/logic/payment_controller.dart`** | Meneruskan `privateKeyHex: privateKey` pada jalur audit `recordLevyPaymentAudit(...)` dan `recordQrisPaymentAudit(...)`. |
| **`lib/src/features/verification/presentation/screens/consent_request_screen.dart`** | Menghapus `?? '0x0'` pada pengambilan `getPrivateKeyUseCaseProvider()`; jika `privateKey == null \|\| privateKey.isEmpty`, melempar `ValidationFailure('Private key not found in secure storage')`. |
| **`lib/src/features/verification/presentation/screens/privacy_audit_screen.dart`** | Menghapus `?? '0x0'` pada tombol pencabutan akses (`revokeAccess`); jika private key absen, menampilkan `SnackBar` merah dan menghentikan eksekusi sebelum memanggil controller. |

---

## 4. Pembaruan Tooling, Staging Seed, & Konfigurasi Environment

### 4.1 `tools/merchant_sim/merchant_sim.dart`
- Memperbarui `requestPayload` yang dikirim ke `POST /verification/requests` agar menyertakan parameter tanda tangan QR dinamis wisatawan:
  - `'v': v ?? 1`
  - `'exp': expSec`
  - `'sig': sig`
  *(Selaras dengan validasi ketat EIP-191 Dynamic QR & anti-replay nonce di middleware `ezsign-core`.)*

### 4.2 `tools/seed_staging.sh`
- **Safe `.env` Loading:** Memuat `/home/ganen/ezsign-core/.env` melalui Node `dotenv.parse(...)` sehingga variabel bernilai spasi (seperti `RATE_LIMIT_WINDOW="1 minute"`) tidak memicu error `bash source`.
- **Verifikasi & Mint On-Chain `GoldToken` (`IDRT`):**
  - Memverifikasi `chainId == 1337` dan bytecode kontrak IDRT `0x338F940F4231662Dd9a689DdC4691450de932Be5` via `ethers.JsonRpcProvider`.
  - Melakukan `idrt.mint(...)` on-chain sebesar `5.000.000 IDRT` ke wallet uji wisatawan `0x959922bE3CAee4b8Cd9a407cc3ac1C251C2007B1` *(tercatat pada Fase 0 di blok `#945`, tx `0x508586ddf2714ed71f562e917b721d07ccec7f1a28b32e9a8b2d2a8d61662898`)*.
- **Seeding Konsorsium Merchant & Verifikasi Resolver:**
  - Melakukan upsert 12 merchant konsorsium (`MCH-3311` / `ID1020000003311`, `MCH-5520`, dst.) ke PostgreSQL `ezsign.konsorsium_merchants` dan mengecek `GET /api/v1/merchants/resolve?nmid=ID1020000003311`.

### 4.3 Penyelarasan Kontrak `IDRT`, `CHAIN_ID`, & `env/external_test.json`
- **`docker-compose.staging.yml`:** Menyelaraskan `CHAIN_ID: 1337` (sebelumnya `1338`) dan `IDRT_CONTRACT_ADDRESS: "0x338F940F4231662Dd9a689DdC4691450de932Be5"` (sebelumnya `0xF12b5dd4...`).
- **`env/dev.example.json` & `env/staging.example.json`:** Memperbarui `IDRT_CONTRACT_ADDRESS` ke `0x338F940F4231662Dd9a689DdC4691450de932Be5` serta `CHAIN_ID: "1337"` pada `staging.example.json`.
- **`env/external_test.json`** *(terlindungi `.gitignore` via `env/*.json`)*: Konfigurasi build APK eksternal melalui Cloudflare Tunnel HTTPS:
  - `RPC_URL`: `"https://besu.nenorae.my.id"`
  - `GRAPHQL_URL`: `"https://indexer.nenorae.my.id/graphql"`
  - `EZSIGN_API_URL`: `"https://api.nenorae.my.id/api/v1"`
  - `CHAIN_ID`: `"1337"`, `IDRT_CONTRACT_ADDRESS`: `"0x338F940F4231662Dd9a689DdC4691450de932Be5"`, `BAPENDA_TREASURY_ADDRESS`: `"0x3565E871c841A8cE127B0e05Eb512a865F93845B"`, `LIVENESS_MODE`: `"simulated"`.

---

## 5. Pembaruan Unit Test & Hasil Verifikasi Nyata (`2026-12-16`)

### 5.1 Pembaruan 8 Berkas Test (`+257` baris)
Seluruh suite pengujian yang memanggil endpoint `/verify-identity` diperbarui agar mensimulasikan `POST /web3/challenge` (mengembalikan domain `EzSignLogging` v`1.0.0`, `chainId: 1337`, `verifyingContract: 0x2E1f232a9439C3D459FcEca0BeEf13acc8259Dd8`) dan menyuntikkan `privateKeyHex` uji ke layanan:
- `test/milestone2_test.dart` (`+44`)
- `test/milestone3_test.dart` (`+25`)
- `test/milestone4_test.dart` (`+22`)
- `test/milestone5_test.dart` (`+49`)
- `test/milestone6_test.dart` (`+25`)
- `test/phase4_consent_audit_test.dart` (`+46`)
- `test/phase7_merchant_handshake_test.dart` (`+22`)
- `test/phase9_liveness_simulation_test.dart` (`+24`)

### 5.2 Hasil Eksekusi Langsung (Diverifikasi Ulang `2026-12-16`)

| Pemeriksaan | Perintah Eksekusi | Hasil Teramati (`2026-12-16`) | Status |
| :--- | :--- | :--- | :---: |
| **Reality Guard CI** | `bash tools/reality_guard.sh` | **13 / 13 `[PASS]`** (`🎉 [REALITY GUARD HIJAU]`, exit code `0`) | ✅ **LULUS** |
| **Static Analyzer** | `flutter analyze` | **0 error** (`error •` = `0`); catatan transparan: `150 issues found` bertipe `info`/`warning` (pra-existing `avoid_catches_without_on_clauses` & `unused_import`, menyebabkan exit code `1` tanpa flag `--no-fatal-*`) | ✅ **0 Error** |
| **Full Unit & Widget Test Suite** | `flutter test --reporter=expanded` | **`+292: All tests passed!`** (`292/292` test lulus, 0 skipped, 0 failed) | ✅ **LULUS** |

---

## 6. Item Tertunda Menuju Fase 3 Android (Zero Fake-Pass)

Laporan ini **hanya** mencatat selesainya implementasi Fase 0 (`K-W3`) yang sudah ada di kode `qrypta` saat ini. Sesuai dokumen [`RENCANA_PERUBAHAN_ANDROID_QRYPTA_FASE_3.md`](/home/ganen/ezsign-core/todo/RENCANA_PERUBAHAN_ANDROID_QRYPTA_FASE_3.md), item berikut **masih berstatus belum dikerjakan** dan menunggu eksekusi Fase 3:
1. **P0 (#1–#4):** Injeksi `web3Client` pada `txRecoveryServiceProvider`, startup recovery & `outboxWorker` pada `main.dart`, proteksi `erc20_service`/`payment_controller` (nonce lokal & guard double-submit), serta penetapan strategi FCM/CSCA.
2. **P1 (#5–#6):** Penyelarasan `network_security_config.xml` & pembersihan fallback `_deriveWsUrl` terhadap `wss://api.nenorae.my.id/api/v1/ws/handshake`.
3. **P2 (#7–#9):** Pembuatan `verify_web3_signature.js`, pemutakhiran `docs/work/L4_E2E_TEST_SHEET.md` (`E1`–`E24`), rebuild APK rilis dengan `env/external_test.json` (`*.nenorae.my.id`), dan eksekusi uji lapangan perangkat Android NFC fisik (`E1`–`E24`).
