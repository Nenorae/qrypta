# Laporan Teknis Persiapan & Hardening Android Qrypta — Fase 3 (`P0–P2` & Build Rilis Produksi)

**Tanggal:** 16 Desember 2026  
**Repositori:** `/home/ganen/qrypta` (branch `fix/real-behavior`) & orkestrasi/verifikasi lintas `/home/ganen/ezsign-core`  
**Referensi Rencana Kerja:** `REKAP_KERJA_PERSIAPAN_ANDROID_QRYPTA_FASE_3.md` / `RENCANA_PERUBAHAN_ANDROID_QRYPTA_FASE_3.md` (`docs/rekap_pengujian_brutal/` di `ezsign-core`)  
**Status:** ✅ **Selesai pada L0/L1, APK Rilis Produksi, Seeding, & Oracle On-Chain Live** · ⏭️ **Uji Perangkat Fisik `L4` (`E1`–`E24`) Menunggu Hardware Android ber-NFC & e-Paspor RI**

---

## 1. Ringkasan Eksekutif

Seluruh perubahan teknis wajib (**P0 #1–#4**), keputusan arsitektural jujur (**P1 #5–#6**), serta *hardening* keamanan dan oracle kriptografi (**P2 #7–#9**) pada aplikasi Android Qrypta telah diimplementasikan dan diverifikasi end-to-end hingga menghasilkan **APK rilis Android stage produksi (`--dart-define-from-file=env/prod.json`)** yang mengarah langsung ke infrastruktur publik `https://*.nenorae.my.id` tanpa variabel dummy.

Verifikasi pra-pekerjaan juga mengonfirmasi bahwa celah `RATE_LIMIT_WINDOW=1 minute` pada `ezsign-ctl.sh` telah diperbaiki sebelumnya pada komit `c5ce425` (`load_env_file` menggunakan Node `dotenv.parse`). Dalam proses pengujian end-to-end, ditemukan pula ketidakcocokan *mixed-case checksum* EIP-55 pada `CAFE_MERCHANT_WALLET` dan `TOUR_MERCHANT_WALLET` di `tools/seed_staging.sh` (yang dapat menyebabkan kegagalan `EthereumAddress.fromHex` pada `web3dart`), dan telah diperbaiki serta di-seed ulang ke PostgreSQL `ezsign.konsorsium_merchants`.

---

## 2. Rincian Implementasi (`P0 #1–#4`, `P1 #5–#6`, `P2 #7–#9`)

### 2.1 Prioritas P0 — Correctness Finansial, Recovery, Nonce, & Sinkronisasi

1. **P0 #1 — Injeksi `Web3Client` pada `txRecoveryServiceProvider`**
   - **Berkas:** `lib/src/core/providers/foundation_providers.dart`, `lib/src/core/transaction/state_machine/tx_recovery_service.dart`
   - **Perubahan:** `txRecoveryServiceProvider` kini meneruskan `ref.watch(blockchainServiceProvider).client` ke `TxRecoveryService(web3Client: ...)` sehingga `recoverUnresolvedIntents()` tidak pernah lagi berhenti di log `"No Web3Client injected for tx recovery"`. `TxRecoveryService.recoverUnresolvedIntents()` juga menambahkan `Duration rpcTimeout = const Duration(seconds: 4)` agar proses startup tetap responsif saat jaringan lambat atau offline, sementara `pollReceiptUntilMined()` langsung melakukan *initial poll* sebelum jeda interval.

2. **P0 #2 — Eksekusi Recovery `TxIntent` & Inisialisasi Outbox Saat Startup dan Resume**
   - **Berkas Baru:** `lib/src/core/services/sync/startup_sync_coordinator.dart`
   - **Berkas Terkait:** `lib/main.dart`
   - **Perubahan:**
     - `main.dart` membuka box Hive `audit_transactions_box` dan `btid_credential_box` sejak bootstrap.
     - `_InitializerState._initialize()` memanggil `await ref.read(startupSyncCoordinatorProvider).initializeOnStartup()`.
     - `StartupSyncCoordinator.initializeOnStartup()` menyalakan `outboxWorker.startPeriodicSync()`, memulihkan intent `broadcasted`/`pending` melalui `recoverUnresolvedIntents()`, menyinkronkan status transaksi `levy` terkonfirmasi ke `btidCredentialProvider` serta `AuditStorageService`, merefresh token/verifikasi (`tokenNotifierProvider`, `verificationControllerProvider`), dan memicu flush outbox latar belakang tanpa memblokir rendering UI.
     - `AppLockWrapper` pada `main.dart` menghubungkan `AppLifecycleState.resumed` dengan `networkHealthProvider.notifier.checkHealth()` + `startupSyncCoordinatorProvider.onAppResumed()`, dan mendengarkan transisi pemulihan jaringan untuk memicu `onNetworkRecovered(...)`.

3. **P0 #3 — Proteksi Double-Tap Transfer, Konkurensi Nonce Lokal, & Sinkronisasi `ChainId`**
   - **Berkas Baru:** `lib/src/core/services/blockchain/wallet_nonce_manager.dart`
   - **Berkas Terkait:**
     - `lib/src/core/services/blockchain/erc20_service.dart` (`sendErc20Token`)
     - `lib/src/core/services/blockchain/native_currency_service.dart` (`sendTransaction`)
     - `lib/src/core/services/blockchain/blockchain_service.dart` (`BlockchainService`, `blockchainServiceProvider`)
     - `lib/src/features/transaction/logic/payment_controller.dart` (`payTouristLevy`, `payQrisMerchant`)
     - `lib/src/features/transaction/logic/send_controller.dart` (`send`)
   - **Perubahan:**
     - `WalletNonceManager` menserialisasi transaksi per alamat pengirim secara internal, mengambil `max(eth_getTransactionCount(..., pending), localNextNonce)`, meneruskan `nonce` + `chainId` eksplisit saat signing, menaikkan `localNextNonce` hanya setelah broadcast berhasil, dan melakukan resinkronisasi + 1× retry otomatis bila node membalas `nonce too low`, `already known`, atau `replacement transaction underpriced`.
     - `BlockchainService` membagikan satu instance `WalletNonceManager` yang sama untuk transaksi native ETH dan ERC-20 `IDRT` (`blockchainServiceProvider` juga menyuntikkan `outboxRepositoryProvider` dan `auditStorageServiceProvider`).
     - `PaymentController` menerapkan guard sinkron `if (state.isLoading || state.isTransferring) throw const ValidationFailure(...)` di awal `payTouristLevy()` dan `payQrisMerchant()`, serta membungkus seluruh alur dalam `try/catch` sehingga flag loading selalu direset apabila validasi atau penyimpanan awal melempar error. `SendController.send()` juga menambahkan guard `if (state.isSending) return;`.

4. **P0 #4 — Pengisian `onItemSynced` Callback untuk Update Status `AuditTransactionModel` & Idempotensi**
   - **Berkas:** `lib/src/core/data/models/audit_transaction_model.dart`, `lib/src/core/services/blockchain/audit_storage_service.dart`, `lib/src/core/outbox/outbox_worker.dart`, `lib/src/core/providers/foundation_providers.dart`
   - **Perubahan:**
     - `AuditTransactionModel.copyWith` mendukung `bool clearLastError = false`.
     - `AuditStorageService` menambahkan `findAuditByTxRef(String txRef)` dan `markAuditSyncedByOutbox(...)`.
     - `OutboxWorker` mengekspose `isPeriodicSyncActive`, `lastSyncCallbackError`, serta callback `onItemSynced` yang dipanggil setelah item outbox menerima respons 2xx (`synced`).
     - `outboxWorkerProvider` mengaitkan `onItemSynced` ke `auditStorageServiceProvider.markAuditSyncedByOutbox(...)`.

### 2.2 Prioritas P1 — Keputusan Jujur Tanpa Fake-Pass (`Non-FCM` & `CSCA RI`)

5. **P1 #5 — Real-time Merchant Handshake (`Choice B: Non-FCM Honest Scope`)**
   - **Analisis & Keputusan:** Repositori tidak memiliki `android/app/google-services.json` maupun kredensial Firebase Admin di backend `ezsign-core`. Membuat konfigurasi Firebase dummy akan melanggar aturan *Zero Fake-Pass*. Oleh karena itu diputuskan **Choice B**:
     - `TabHome` / `HomeScreen` (`lib/src/features/home/presentation/screens/home_screen.dart`) menginisialisasi `realtimeChannelServiceProvider` saat `btidCredentialProvider` aktif.
     - `AppLifecycleState.resumed` dan re-koneksi WebSocket otomatis memanggil `syncMissedRequests()` agar permintaan persetujuan dari merchant (`GET /verification/pending`) langsung tertarik ketika pengguna membuka atau kembali ke aplikasi.
     - Batas arsitektural ini didokumentasikan secara eksplisit pada skenario `E16` di `docs/work/L4_E2E_TEST_SHEET.md` v2.0.

6. **P1 #6 — Trust Anchor Sertifikat CSCA RI (`Honorary Real-Cert Gate`)**
   - **Analisis & Keputusan:** Tidak ditemukan file sertifikat `.pem`/`.der` resmi Direktorat Jenderal Imigrasi RI di disk (`/home/ganen`). Pembuatan sertifikat self-signed/tiruan ditolak tegas demi integritas kriptografis.
   - `CscaTrustStore` tetap beroperasi dalam mode jujur: menampilkan status `UNVERIFIED · NO TRUST ANCHOR` apabila belum ada `.pem`/`.der` resmi yang ditempatkan di `assets/certs/csca/`, dan siap memverifikasi secara kriptografis begitu sertifikat resmi tersedia pada skenario `E18`–`E18d`.

### 2.3 Prioritas P2 — Security Hardening, WebSocket Parser, Oracle Web3, & Dokumen `L4`

7. **P2 #7 — Hardening `network_security_config.xml` Rilis**
   - **Berkas:** `android/app/src/main/res/xml/network_security_config.xml`, `android/app/src/main/AndroidManifest.xml`
   - **Perubahan:**
     - `network_security_config.xml` rilis menetapkan `<base-config cleartextTrafficPermitted="false">` dengan `<trust-anchors><certificates src="system" /></trust-anchors>` saja (menghapus IP Tailscale `100.73.28.17` dan menghapus `<certificates src="user" />`).
     - `AndroidManifest.xml` mendeklarasikan `android:networkSecurityConfig="@xml/network_security_config"`.

8. **P2 #8 — Perbaikan `RealtimeChannelService.deriveWsUrl()` & Sanitasi Placeholder**
   - **Berkas:** `lib/src/core/services/realtime/realtime_channel_service.dart`, `tools/check_apk_release.sh`
   - **Perubahan:**
     - Mengganti interpolasi naif `'wss://$httpUrl'` dan fallback `'wss://staging.qrypta.local/ws/handshake'` dengan static helper `RealtimeChannelService.deriveWsUrl(String httpUrl)` berbasis `Uri.tryParse` (mengonversi `https` → `wss`, `http` → `ws`, normalisasi `/api/v1` + path `/ws/handshake`, dan mengembalikan `''` jika kosong).
     - `connect()` dan `syncMissedRequests()` melakukan guard apabila `wsBaseUrl` / `apiBaseUrl` kosong serta mengekspos `lastError` dan `wsBaseUrl`.
     - `tools/check_apk_release.sh` menambahkan **Check 7** yang memindai `lib/*/libapp.so`, `*.dex`, dan `assets/*` terhadap string terlarang: `qrypta.id`, `qrypta.local`, `wss://https://`, `ws://http://`, dan `100.73.28.17`.

9. **P2 #9 — Pembuatan Oracle Independen `tools/verify_web3_signature.js` & Pembaruan `L4_E2E_TEST_SHEET.md` (v2.0)**
   - **Berkas Baru:** `tools/verify_web3_signature.js` (`chmod +x`)
   - **Fungsi Oracle:** Mengambil receipt & transaksi via Besu JSON-RPC, memverifikasi status `0x1` dan target `EzSignLoggingProxy`, mendekode calldata `recordVerification(payload, clientSignature, guarantorSignature)`, menghitung ulang digest EIP-712 (`EzSignLogging` `v1.0.0`, `chainId 1337`), mengeksekusi `ecrecover` pada `clientSignature` dan `guarantorSignature`, memastikan `recoveredClient != Web2VirtualWallet`, mencocokkan `--wallet` opsional, dan memverifikasi konsistensi event `LogSaved`.
   - **`docs/work/L4_E2E_TEST_SHEET.md` v2.0:** Diperbarui memakai build `--dart-define-from-file=env/prod.json`, `E2` `chainId 1337 (0x539)`, cakupan eksplisit Choice B pada `E16`, drop-in opsional CSCA RI pada `E18`, serta skenario baru **`E19`–`E24`** (double-tap transfer/nonce, force-kill startup recovery, outbox offline & sync indicator, oracle `verify_web3_signature.js`, sertifikat HTTPS release TLS, dan WebSocket reconnect + API 429).

### 2.4 Konfigurasi Production Stage (Zero Dummy) & Fix Checksum Merchant

- **`env/prod.json` & `env/prod.example.json` (plus penyelarasan `env/staging.json`, `env/staging.example.json`, `.env`, dan hint di `lib/src/core/config/config_error_app.dart`):**
  - `FLAVOR="prod"`
  - `RPC_URL="https://besu.nenorae.my.id"`, `CHAIN_ID="1337"`, `NETWORK_NAME="Hyperledger Besu Bali Consortium"`, `CURRENCY_SYMBOL="ETH"`
  - `GRAPHQL_URL="https://indexer.nenorae.my.id/graphql"`
  - `EZSIGN_API_URL="https://api.nenorae.my.id/api/v1"`
  - `IDRT_CONTRACT_ADDRESS="0x338F940F4231662Dd9a689DdC4691450de932Be5"` (`Rupiah Token` / `IDRT`, `18` desimal)
  - `BAPENDA_TREASURY_ADDRESS="0x3565E871c841A8cE127B0e05Eb512a865F93845B"`
  - `LIVENESS_MODE="simulated"` *(wajib jujur sesuai Golden Rule R4 & Reality Guard Check 13 karena belum ada modul anti-spoofing ML biometric nyata)*
- **Perbaikan EIP-55 `tools/seed_staging.sh`:** Mengoreksi `CAFE_MERCHANT_WALLET` menjadi `0x3311A9908f8718E237ADE73708ab59f212284be0` dan `TOUR_MERCHANT_WALLET` menjadi `0x5520E5fF38a7C645BCf56b823e590d9a6C9cf141`, lalu dijalankan ulang terhadap database & Besu live (terverifikasi HTTP 200 di `/api/v1/merchants/resolve?nmid=ID1020000003311`).

---

## 3. Hasil Verifikasi Nyata (Tanpa Dummy / Tanpa Fake-Pass)

| Pemeriksaan | Perintah / Target | Hasil Nyata Teramati |
| :--- | :--- | :--- |
| **Reality Guard CI** | `bash tools/reality_guard.sh` | **13/13 `[PASS]`** (`🎉 [REALITY GUARD HIJAU]`, exit 0) |
| **Static Analyzer** | `flutter analyze --no-fatal-infos` | **0 error** pada seluruh codebase & **0 issues** pada 17 file baru/terdampak |
| **Unit & Widget Tests** | `flutter test --reporter=compact` | **`305/305` lulus** (`0` failed, `0` skipped — naik dari `292`, termasuk 13 test baru di `test/phase3_android_hardening_test.dart`) |
| **Build APK Rilis Produksi** | `flutter build apk --release --dart-define-from-file=env/prod.json` | **`app-release.apk` (`111.3MB`)** built bersih, SHA-256 `12f2d2119436f620412e78eecb1ced89e1d94ebcf9e21528528d292a528ccbec` |
| **Inspeksi APK (`Check 1–7`)** | `./tools/check_apk_release.sh build/app/outputs/flutter-apk/app-release.apk` | **7/7 `[PASS]`** (`✅ [APK CHECK LULUS]`), `strings` pada `libapp.so` memverifikasi endpoint `https://*.nenorae.my.id`, alamat `IDRT`/`BAPENDA` asli, dan **0** string terlarang |
| **Inspeksi XML Manifest** | `aapt dump xmltree` pada APK | `android:networkSecurityConfig` mengarah ke resource XML dengan `cleartextTrafficPermitted=0` & `<certificates src="system" />` |
| **Endpoint Cloudflare Live** | `besu`, `api`, `indexer`, `explorer` `*.nenorae.my.id` | Besu `eth_chainId` → `0x539`, API `/health` → `HTTP 200 UP`, Indexer GraphQL → `HTTP 200`, Explorer → `HTTP 200` |
| **Seeding DB & Resolver** | `tools/seed_staging.sh` + `/merchants/resolve?nmid=ID1020000003311` | `5000000.0 IDRT` terkonfirmasi on-chain, 12 merchant ter-upsert dengan alamat EIP-55 valid |
| **Oracle EIP-712 Live (`--wallet`)** | `node tools/verify_web3_signature.js` pada tx Besu `#2294` (`0x63a55b83...`) & `#2295` (`0xc7d9d045...`) dengan `--wallet 0xA2fFeFcd9337bE322a5f961966D19d5109Cda92d` | **9/9 cek `[PASS]`** (`recoveredClient` cocok & bukan dompet virtual Web2 `0x061f84a8...`, exit `0`); uji negatif mismatch `--wallet 0x...dEaD` → gagal jujur exit `1` |
| **Oracle TX Besu (`verify_tx.sh`)** | `./tools/verify_tx.sh 0x933817f1... https://besu.nenorae.my.id` | Status `0x1`, Block `2357`, valid |

---

## 4. Gerbang Tersisa

Uji perangkat keras lapangan **`L4` (`E1`–`E24`)** membutuhkan perangkat fisik smartphone Android dengan chip NFC serta ≥ 2 e-Paspor RI fisik dan berada pada ruang lingkup eksekusi Fase 3 `ezsign-core` (`RENCANA_KERJA_PENGUJIAN_BRUTAL_WEB2_WEB3.md`).
