# REALITY GATE — STATUS GO/NO-GO RILIS
**Sesuai:** `RENCANA_KERJA_ELIMINASI_FALLBACK_PALSU.md` §7, `RENCANA_KERJA_VERIFIKASI_CHIP_PASPOR_DG2.md` §6, & `RENCANA_PERUBAHAN_ANDROID_QRYPTA_FASE_3.md`  
**Tanggal evaluasi:** 16 Desember 2026 (Evaluasi ulang pasca Fase 0 `K-W3` & Fase 3 `P0–P2` Android Hardening + APK Rilis Produksi)  
**Evaluator:** Automated CI/L1 suite + Honest Hardware Gate Audit  

---

## CHECKLIST

| # | Kriteria | Status | Bukti / Catatan |
| :-- | :------- | :----- | :-------------- |
| 1 | `reality_guard.sh` hijau; tidak ada literal palsu; tidak ada catch penelan error (R1-R3) | ✅ LULUS | 13/13 aturan lolos. Output: `🎉 [REALITY GUARD HIJAU]` (diverifikasi ulang 16 Des 2026) |
| 2 | APK rilis tidak memuat `.env`/loopback; `ConfigValidator` menolak konfigurasi tidak sah (R5) | ✅ LULUS | `.env` tidak ada di assets APK, `ConfigValidator` aktif, `check_apk_release.sh` Check 1–7 lulus pada APK rilis `env/prod.json` (`https://*.nenorae.my.id`), `network_security_config.xml` blokir cleartext & cert user |
| 3 | Seluruh F-01..F-24, DG2 Fase 1–6, Fase 0 `K-W3`, & Persiapan Android Fase 3 (`P0–P2`) selesai di `PROGRESS.md` | ✅ LULUS | 24/24 temuan baseline + DG2 Fase 1–6 + Fase 0 `K-W3` + Fase 3 `P0–P2` tuntas (`305/305` unit/widget test lulus) |
| 4 | L2 integrasi dan L3 chaos hijau pada nightly | ⚠️ INFRA AKTIF · NIGHTLY PENDING | Layanan live (`*.nenorae.my.id`) aktif & seeded (`tools/seed_staging.sh`); suite eksternal `ezsign-core` (`69/69`) sudah lulus, menunggu koneksi nightly cron |
| 5 | Lembar L4 (`E1-E24`, termasuk uji e-Paspor RI, `DG2`/`PACE-GM`, startup recovery, nonce/outbox, & oracle Web3) lulus pada ≥ 2 perangkat fisik | ⏭️ PENDING HARDWARE | `docs/work/L4_E2E_TEST_SHEET.md` v2.0 siap (`E1`–`E24`). Memerlukan: 2 HP Android ber-NFC fisik, ≥ 2 e-Paspor RI fisik (dengan Choice B non-FCM di `E16` & drop-in CSCA opsional di `E18`). Environment saat ini: server Linux headless. |
| 6 | Setiap "sukses" di UI diverifikasi oracle independen (`verify_tx.sh`, `verify_web3_signature.js`, & `check_apk_release.sh`) | ✅ LULUS (Oracle & APK) / ⏭️ PENDING L4 UI | `tools/check_apk_release.sh` Check 1–7 lulus pada APK rilis produksi `111.3MB`; `tools/verify_web3_signature.js` (9/9 cek EIP-712) & `tools/verify_tx.sh` terbukti lulus terhadap transaksi live Besu |
| 7 | Skenario "server mati" tidak menghasilkan satu pun status Paid/Approved/Revoked/BTID palsu | ✅ LULUS (L1) | Diverifikasi pada level unit test: seluruh crash path menghasilkan AppFailure, bukan status sukses. L3/L4 chaos memerlukan staging. |
| 8 | Lencana liveness "SIMULASI" terlihat dan tercatat sebagai `SIMULATED` | ✅ LULUS | Phase 9 widget test lulus; model coercion anti-fake-pass aktif. |
| 9 | Dokumentasi diperbarui jujur (§6.8); tidak ada klaim fitur belum ada | ✅ LULUS | PROGRESS.md, 10 laporan fase, lembar L4 disiapkan. |
| 10 | Tinjauan PII: tidak ada MRZ/nomor paspor/nama lengkap di log atau payload audit (R9, D-8) | ✅ LULUS | ActorRef zero-PII (salted HMAC-SHA256), passportHash HMAC, tidak ada nama plaintext di audit. |
| 11 | **[F-19]** Tidak ada "Fast Demo Mode" / `demoJamesWilson()` di APK staging/prod | ✅ LULUS | 0 hit grep di lib/; guard CI Check 5 hijau. |
| 12 | **[F-20]** Tidak ada `127.0.0.1`/`localhost` di kode Dart config | ✅ LULUS | 0 hit di lib/src/core/config/ dan lib/src/core/graphql/; guard CI Check 7 hijau. |
| 13 | **[F-03b]** Tidak ada jalur Visa/Counter QR yang menghasilkan "Paid" tanpa tx nyata | ✅ LULUS | Jalur non-wallet melempar ValidationFailure; 0 keccak256 palsu. |
| 14 | **[F-09b/F-10b]** Grep `Rp 2.480.000` dan `0x7b2f8a1e` di lib/ = 0 hasil | ✅ LULUS | Guard CI Check 1 hijau. |
| 15 | **[F-11b/F-12b/F-13b]** Model fromJson tanpa default palsu | ✅ LULUS | `BtidCredentialModel.fromJson` throws FormatException; `AuditTransactionModel.fromJson` tanpa default James Wilson. Guard hijau. |
| 16 | **[F-14b]** Tidak ada MCH-3311/MCH-5520/coffee/tour di build prod | ✅ LULUS | Guard CI Check 8 hijau. |
| 17 | **[F-15b]** Ketiga titik `triggerMerchantSimulation` dihapus dari build staging/prod | ✅ LULUS | 0 hit grep di lib/; guard CI Check 6 hijau. |
| 18 | **[F-21]** Tidak ada `catch (_) {}` kosong di lib/ | ✅ LULUS | Guard CI Check 9 hijau. |

---

## RINGKASAN KEPUTUSAN

| Aspek | Status |
| :--- | :--- |
| **Kesiapan Kode** | ✅ GO — Seluruh temuan, DG2 Fase 1–6, Fase 0 `K-W3`, & Fase 3 `P0–P2` tuntas (`305/305` test lulus, reality guard `13/13` hijau, `check_apk_release.sh` `7/7` lulus) |
| **Kesiapan Infrastruktur** | ✅ READY — Stack `ezsign-core` (6 Besu QBFT, Vault, PostgreSQL, RabbitMQ, Redis, Fastify, TX-Worker), QrypScan, Cloudflare `*.nenorae.my.id`, & merchant/IDRT seed (`tools/seed_staging.sh`) aktif & terverifikasi |
| **Kesiapan Hardware Testing** | ⏭️ PENDING — Memerlukan ≥ 2 HP Android fisik ber-NFC + ≥ 2 e-Paspor RI fisik untuk mengeksekusi lembar uji `L4` (`E1–E24`) |
| **Kesiapan Rilis Prod** | ❌ NO-GO (Menunggu Uji Fisik L4) — APK rilis produksi `app-release.apk` (`env/prod.json`) telah built & lolos verifikasi statis/oracle; rilis publik penuh menunggu eksekusi uji perangkat fisik `E1–E24` (`L4_E2E_TEST_SHEET.md` v2.0) & peningkatan modul liveness dari `simulated` bila dipersyaratkan produksi final |

**Rekomendasi:** APK rilis stage produksi (`build/app/outputs/flutter-apk/app-release.apk`, built dengan `--dart-define-from-file=env/prod.json`) siap dipasang dan diuji langsung di perangkat Android fisik ber-NFC (`E1`–`E24`). Status **NO-GO** untuk distribusi publik penuh tetap dipertahankan sampai lembar `L4` (`E1`–`E24`) lulus pada perangkat dan e-Paspor RI fisik.
