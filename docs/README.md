# Dokumentasi Teknis Qrypta & Bali Tourist ID

Direktori ini memuat seluruh dokumentasi arsitektur sistem, spesifikasi protokol kriptografi, blueprint integrasi, laporan audit temuan kesalahan, serta analisis teknis mendalam per modul kode.

---

## 0. Laporan Audit & Debugging Lapangan
- [Audit Temuan Kesalahan & Fallback Palsu](AUDIT_TEMUAN_KESALAHAN_DAN_FALLBACK_PALSU.md): Laporan investigasi menyeluruh atas macetnya pemindai OCR paspor fisik, konfigurasi localhost di APK rilis, seluruh blok *silent fallback* tiruan (keccak256 palsu), dan dekonstruksi hasil uji testing.
- [Log Perbaikan R8 Build Release](RELEASE_FIX_LOG.md): Catatan teknis pemecahan error minifikasi R8 ProGuard pada paket Google ML Kit.

---

## 1. Arsitektur Sistem & Spesifikasi Ekosistem (`docs/architecture/`)

Dokumentasi tingkat sistem untuk integrasi ekosistem Bali Tourist ID dan fondasi Web3 Qrypta:

| Dokumen | Deskripsi Teknis |
| :--- | :--- |
| [Tourist App (Path 1)](architecture/BEDAH_TEKNIS_BALI_TOURIST_ID_PATH1_TURIS_APP.md) | Dekonstruksi alur aplikasi turis, pemindaian ICAO Doc 9303 MRZ, ePassport NFC (BAC/PACE), dynamic rotating QR (45s), dan selective disclosure. |
| [Merchant App](architecture/BEDAH_TEKNIS_BALI_TOURIST_ID_MERCHANT_APP.md) | Arsitektur Relying Party, zero-photocopy engine, template izin berbasis tujuan, integrasi perhotelan (PMS), rental kendaraan, dan age gate. |
| [Government Portal](architecture/BEDAH_TEKNIS_BALI_TOURIST_ID_GOVERNMENT_PORTAL.md) | Trust Anchor, Policy Engine, ledger penerimaan Tourist Levy, registri wisatawan & protokol reveal izin hukum, immutable audit trail. |
| [Comprehensive Technical Analysis V1](architecture/comprehensive_technical_analysis.md) | Konsolidasi arsitektur Clean Architecture, standar kurva secp256k1, HD Wallet BIP-32/BIP-44, dan optimasi background Isolate. |
| [Comprehensive Technical Analysis V2](architecture/comprehensive_technical_analysis_V2.md) | Arsitektur komprehensif lanjutan yang mencakup integrasi likuiditas lintas batas (Cross-Border QRIS) dan bridge fiat-kripto. |
| [Rencana Pengerjaan Qrypta x ezsign-core](architecture/rencana_pengerjaan_qryptaXezsigncore.md) | Blueprint eksekusi integrasi Flutter Qrypta dengan backend middleware ezsign-core, RabbitMQ, tx-worker, dan node Hyperledger Besu. |

---

## 2. Analisis Modul & Kode Sumber (`docs/modules/`)

Dokumentasi audit dan spesifikasi teknis untuk setiap lapisan internal aplikasi (`lib/src/`):

### A. Core Infrastructure
- [Core Architecture Analysis](modules/core_analysis.md): Analisis mendalam `lib/src/core/`, spesifikasi Web3 JSON-RPC, indexer GraphQL, Hive cache, dan audit utang teknis.
- [Core Services Summary](modules/core_services_summary.md): Ringkasan arsitektur service layer (local authentication & gateway blockchain).

### B. Fitur Aplikasi (`lib/src/features/`)
- [Features Overview](modules/features_overview.md): Dekonstruksi menyeluruh arsitektur lintas fitur, dependensi provider, dan evaluasi celah keamanan.
- [Authentication Technical Analysis](modules/auth_technical_analysis.md): Arsitektur Clean Architecture auth, use cases, secure storage, dan state notifier.
- [Authentication Keypair Explanation](modules/auth_keypair_explanation.md): Rincian teknis standar BIP-39, master seed derivation `m/44'/60'/0'/0/0`, dan kompatibilitas Besu/EVM.
- [Home Dashboard Analysis](modules/home_analysis.md): Analisis komponen UI dashboard, status data statis vs dinamis.
- [Home Renovation Plan](modules/home_renovation_plan.md): Rencana migrasi dashboard menjadi full reactive on-chain source of truth.
- [Profile & Settings Analysis](modules/profile_technical_analysis.md): Modular grouping, auto-lock state, dan hardware biometric gatekeeper untuk reveal secrets.
- [Tokens Feature Analysis](modules/tokens_analysis.md): Strategi aset terverifikasi Rupiah Token (IDRT), konfigurasi `.env`, dan verifikasi saldo hybrid RPC.
- [Tokens IDRT Refactor Plan](modules/tokens_rencana_refactor_idrt.md): Rencana teknis pembersihan token discovery dinamis menuju model IDRT terkurasi.
- [Transaction Feature Analysis](modules/transaction_analysis.md): Siklus hidup transaksi on-chain, offline signing, broadcast, dan polling receipt.

---

## 3. Laporan Progres Kerja & Gerbang Verifikasi (`docs/work/`)

Dokumentasi pelaksanaan rencana kerja (`RENCANA_KERJA_ELIMINASI_FALLBACK_PALSU.md`, `RENCANA_KERJA_VERIFIKASI_CHIP_PASPOR_DG2.md`, `RENCANA_PERBAIKAN_EFCOM_TAG5C_NFC.md`) serta integrasi `K-W3` dengan `ezsign-core`:

### A. Ringkasan Status & Gerbang Rilis
- [PROGRESS.md](work/PROGRESS.md): Pelacakan progres induk Phase 0–10, DG2 Fase 1–6, Fase 0 `K-W3`, serta Fase 3 Pre-L4 Hardening (`P0–P2`).
- [REALITY_GATE_STATUS.md](work/REALITY_GATE_STATUS.md): Evaluasi status GO/NO-GO rilis berbasis bukti L0/L1/APK rilis produksi (`305/305` test, oracle live) dan gerbang uji fisik L4.
- [L4_E2E_TEST_SHEET.md](work/L4_E2E_TEST_SHEET.md): Lembar uji v2.0 skenario perangkat fisik Android ber-NFC dan e-Paspor RI (`E1`–`E24`).

### B. Laporan Fase Eliminasi Fallback Palsu (`Phase 0–10`), `K-W3`, & Persiapan Fase 3 (`P0–P2`)
- [FASE_3_ANDROID_HARDENING_REPORT.md](work/FASE_3_ANDROID_HARDENING_REPORT.md): Laporan penyelesaian P0 (`txRecoveryServiceProvider`, startup/resume sync & outbox periodic sync, `WalletNonceManager` + guard double-tap transfer, `onItemSynced`), P1 (Choice B non-FCM & honest CSCA), P2 (`network_security_config.xml` rilis TLS, `RealtimeChannelService.deriveWsUrl`, oracle `tools/verify_web3_signature.js`, `L4_E2E_TEST_SHEET.md` v2.0 `E1–E24`), fix EIP-55 `seed_staging.sh`, serta build APK rilis produksi `env/prod.json` (`305/305` test, `check_apk_release.sh` Check 1–7).
- [FASE_0_KW3_EIP712_SIGNER_REPORT.md](work/FASE_0_KW3_EIP712_SIGNER_REPORT.md): Implementasi `Web3Eip712Signer` (`EIP-712` / `EIP-191`), eliminasi fallback `'0x'`/`'0x0'`, penyelarasan `GoldToken` (`IDRT`), `seed_staging.sh`, `merchant_sim.dart`, `env/external_test.json` (`*.nenorae.my.id`), dan hasil `292/292` test lulus.
- [PHASE_0_BASELINE_REPORT.md](work/PHASE_0_BASELINE_REPORT.md): Baseline, reproduksi temuan `F-01` s.d. `F-24`, inventaris catch, dan guard CI `reality_guard.sh`.
- [PHASE_1_CONFIG_NETWORK_REPORT.md](work/PHASE_1_CONFIG_NETWORK_REPORT.md): Migrasi `AppConfig` compile-time (`--dart-define-from-file`), `ConfigValidator`, dan `NetworkHealthService`.
- [PHASE_2_FOUNDATION_REPORT.md](work/PHASE_2_FOUNDATION_REPORT.md): `AppFailure` taxonomy, `TxStateMachine`, `TxRecoveryService`, dan `OutboxWorker` Hive.
- [PHASE_3_FINANCIAL_TRANSACTIONS_REPORT.md](work/PHASE_3_FINANCIAL_TRANSACTIONS_REPORT.md): Transaksi finansial Tourist Levy & QRIS IDRT nyata.
- [PHASE_4_CONSENT_REVOCATION_AUDIT_REPORT.md](work/PHASE_4_CONSENT_REVOCATION_AUDIT_REPORT.md): Consent, revocation, dan audit finansial nyata + `ActorRef` zero-PII.
- [PHASE_5A_MRZ_OCR_REPORT.md](work/PHASE_5A_MRZ_OCR_REPORT.md): Mesin OCR MRZ paspor berbasis `camera` + Google ML Kit (`MrzExtractor`, `MrzFrameConsensus`).
- [PHASE_5B_BTID_IDENTITY_REPORT.md](work/PHASE_5B_BTID_IDENTITY_REPORT.md): Penerbitan BTID otoritatif dari backend `ezsign-core` & validasi kedaluwarsa paspor.
- [PHASE_6_QRIS_PARSER_REPORT.md](work/PHASE_6_QRIS_PARSER_REPORT.md): Parser QRIS EMVCo TLV + validasi CRC16/CCITT-FALSE pada background isolate.
- [PHASE_7_MERCHANT_HANDSHAKE_REPORT.md](work/PHASE_7_MERCHANT_HANDSHAKE_REPORT.md): Handshake merchant dua arah (`RealtimeChannelService` WS + HTTP sync fallback + FCM) & `tools/merchant_sim/merchant_sim.dart`.
- [PHASE_8_NFC_PASSIVE_AUTH_REPORT.md](work/PHASE_8_NFC_PASSIVE_AUTH_REPORT.md): Pembacaan chip NFC e-Passport (`BAC` ICAO 9303 + `IsoDep` Secure Messaging) & Passive Authentication (`EF.SOD`).
- [PHASE_9_LIVENESS_SIMULATION_REPORT.md](work/PHASE_9_LIVENESS_SIMULATION_REPORT.md): Pelabelan eksplisit simulasi liveness wajah (`SIMULASI / DEMO`, `verified: false`).
- [PHASE_10_CROSS_CUTTING_REPORT.md](work/PHASE_10_CROSS_CUTTING_REPORT.md): Pengujian lintas fase, oracle `verify_tx.sh`, dan inspektor `check_apk_release.sh`.

### C. Laporan Verifikasi Chip Paspor `EF.DG2`, `PACE-GM`, & `EF.COM` (`DG2_FASE_1..6`)
- [DG2_FASE_1_APDU_READER_REPORT.md](work/DG2_FASE_1_APDU_READER_REPORT.md): Hardening protokol APDU panjang (`0x81`/`0x82`/`0x83`, `6282`, `6Cxx`, `0xB1` + `DO'54`) & reader `EF.DG2`.
- [DG2_FASE_2_PARSER_DECODER_REPORT.md](work/DG2_FASE_2_PARSER_DECODER_REPORT.md): Parser BER-TLV `EF.DG2` (ISO 19794-5) & dekoder dual-format JPEG + JPEG 2000 (OpenJPEG Android bridge).
- [DG2_FASE_3_PA_CSCA_REPORT.md](work/DG2_FASE_3_PA_CSCA_REPORT.md): Passive Authentication kriptografis nyata (RSA PKCS#1 v1.5, RSASSA-PSS, ECDSA Brainpool) & `CscaTrustStore` drop-in `.der`/`.pem`.
- [DG2_FASE_4_PHOTO_VAULT_UI_REPORT.md](work/DG2_FASE_4_PHOTO_VAULT_UI_REPORT.md): Penyimpanan foto lokal terenkripsi AES-256-GCM, profil UI, & kepatuhan privasi R9.
- [DG2_FASE_5_PACE_GM_REPORT.md](work/DG2_FASE_5_PACE_GM_REPORT.md): Protokol `PACE-ECDH-GM-AES-CBC-CMAC` (128/192/256-bit) & AES Secure Messaging.
- [DG2_FASE_6_VERIFICATION_GATE_REPORT.md](work/DG2_FASE_6_VERIFICATION_GATE_REPORT.md): Verifikasi berjenjang L0/L1/APK rilis & pencatatan jujur gerbang hardware L4.
- [HASIL_PERBAIKAN_EFCOM_TAG5C_TAHAP_1_2.md](work/HASIL_PERBAIKAN_EFCOM_TAG5C_TAHAP_1_2.md) & [HASIL_PERBAIKAN_EFCOM_TAG5C_TAHAP_3_4.md](work/HASIL_PERBAIKAN_EFCOM_TAG5C_TAHAP_3_4.md): Perbaikan parser `EF.COM` Tag `5C` & pembacaan opsional untuk `EF.DG2`.
