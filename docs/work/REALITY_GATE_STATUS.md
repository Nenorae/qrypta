# REALITY GATE — STATUS GO/NO-GO RILIS
**Sesuai:** `RENCANA_KERJA_ELIMINASI_FALLBACK_PALSU.md` §7 & `RENCANA_KERJA_VERIFIKASI_CHIP_PASPOR_DG2.md` §6  
**Tanggal evaluasi:** 3 Desember 2026 (Evaluasi ulang pasca DG2 Fase 1–6)  
**Evaluator:** Automated CI/L1 suite + Honest Hardware Gate Audit  

---

## CHECKLIST

| # | Kriteria | Status | Bukti / Catatan |
| :-- | :------- | :----- | :-------------- |
| 1 | `reality_guard.sh` hijau; tidak ada literal palsu; tidak ada catch penelan error (R1-R3) | ✅ LULUS | 13/13 aturan lolos. Output: `🎉 [REALITY GUARD HIJAU]` (diverifikasi ulang 3 Des 2026) |
| 2 | APK rilis tidak memuat `.env`/loopback; `ConfigValidator` menolak konfigurasi tidak sah (R5) | ✅ LULUS | `.env` dihapus total dari Git history & assets APK, `flutter_dotenv` dibuang, ConfigValidator aktif, `check_apk_release.sh` Check 1–6 lulus |
| 3 | Seluruh F-01..F-24 & Rencana DG2 Fase 1–6 selesai di `PROGRESS.md` dengan bukti terlampir | ✅ LULUS | 24/24 temuan baseline (F-01 s/d F-24) selesai; DG2 Fase 1–5 & Fase 6 (L0/L1/APK) tuntas (`290/290` test lulus) |
| 4 | L2 integrasi dan L3 chaos hijau pada nightly | ⏭️ PENDING | Memerlukan staging stack aktif; test L2/L3 di CI belum terkoneksi nightly cron. Infrastruktur siap (docker-compose.staging.yml). |
| 5 | Lembar L4 (`E1-E18d`, termasuk uji e-Paspor RI & `DG2`/`PACE-GM`) lulus pada ≥ 2 perangkat fisik | ⏭️ PENDING HARDWARE | `docs/work/L4_E2E_TEST_SHEET.md` v1.1 siap (`E18`–`E18d`). Memerlukan: 2 HP Android ber-NFC fisik, staging stack aktif, ≥ 2 e-Paspor RI fisik. Environment saat ini: server headless Linux. |
| 6 | Setiap "sukses" di UI diverifikasi oracle independen (`verify_tx.sh` & `check_apk_release.sh`) | ⏭️ PENDING HARDWARE (`verify_tx.sh`) / ✅ LULUS (`check_apk_release.sh`) | `tools/check_apk_release.sh` telah diperbarui (Check 3 NFC + Check 6 PEM private key) dan lulus pada APK rilis staging; `tools/verify_tx.sh` menunggu uji L4 staging aktif. |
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
| **Kesiapan Kode** | ✅ GO — Seluruh temuan & DG2 Fase 1–6 (L0/L1) tuntas, 290/290 test lulus, reality guard 13/13 hijau |
| **Kesiapan Infrastruktur** | ⚠️ CONDITIONAL — docker-compose.staging.yml siap, seed script siap, belum di-deploy aktif |
| **Kesiapan Hardware Testing** | ⏭️ PENDING — Memerlukan 2 HP Android fisik ber-NFC, ≥ 2 e-Paspor RI fisik, staging stack aktif |
| **Kesiapan Rilis Prod** | ❌ NO-GO — L4 hardware test (`E1-E18d`) dan L2/L3 nightly belum dijalankan terhadap staging & e-Paspor nyata |

**Rekomendasi:** Kode & APK rilis staging siap diuji pada perangkat NFC fisik. Produksi **NO-GO** sampai lembar L4 (`E1-E18d`) lulus pada ≥ 2 perangkat fisik dan ≥ 2 e-Paspor RI fisik.
