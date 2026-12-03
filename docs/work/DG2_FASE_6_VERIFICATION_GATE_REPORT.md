# LAPORAN REKAP KERJA: MILESTONE / FASE 6 (VERIFIKASI BERJENJANG L0, L1, BUILD APK RILIS, & GERBANG KELULUSAN L4 JUJUR)

**Proyek:** Qrypta & Bali Tourist ID  
**Master Plan:** [`docs/RENCANA_KERJA_VERIFIKASI_CHIP_PASPOR_DG2.md`](../RENCANA_KERJA_VERIFIKASI_CHIP_PASPOR_DG2.md) (Fase 6 — §6.1, §6.2, §6.3)  
**Branch Kerja:** `fix/real-behavior`  
**Tanggal Eksekusi:** 3 Desember 2026  
**Status Fase 6.1 (L0 Statis, Keamanan, Privasi R9 & Build APK Release):** ✅ **LULUS (Tanpa Fake Pass)**  
**Status Fase 6.2 (L1 Suite Unit, Kriptografi, Protokol & Widget):** ✅ **LULUS (290/290 Test Lulus)**  
**Status Fase 6.3 (L4 Uji Lapangan Fisik `E1–E18d` & e-Paspor RI Nyata):** ❌ / ⚠️ **GAGAL TERPENUHI / TERBLOKIR HARDWARE** *(Lingkungan server Linux headless: `adb devices` = 0 perangkat Android terpasang, tidak ada buku e-Paspor RI fisik, dan container staging `ezsign-core`/`besu` tidak aktif)*

---

## 1. RINGKASAN EKSEKUTIF

Fase 6 menutup seluruh rangkaian kerja `RENCANA_KERJA_VERIFIKASI_CHIP_PASPOR_DG2.md` dengan audit terpadu di tiga jenjang nyata (Level **L0** statis/artefak build, Level **L1** test unit/widget otomatis, dan kesiapan gerbang Level **L4** perangkat fisik):

1. **Pembaruan Inskpektor Artefak APK ([`tools/check_apk_release.sh`](../../tools/check_apk_release.sh)):**
   - Memperketat **Check 3** agar izin `android.permission.NFC` diverifikasi sebagai wajib `[PASS]/[FAIL]` bersama `INTERNET` dan `CAMERA`.
   - Memperbaiki heuristik **Check 6** dari pencarian generik `"-----BEGIN"` menjadi pencocokan blok privat `-----BEGIN ([A-Z0-9 ]+ )?PRIVATE KEY-----` serta gagal keras bila secret/private key ditemukan di `assets/`. Perubahan ini mencegah *false warning* saat sertifikat publik CSCA `-----BEGIN CERTIFICATE-----` ditambahkan ke `assets/certs/csca/`, sementara kebocoran kunci privat tetap digagalkan.
2. **Pembaruan Dokumentasi Uji & Gerbang Rilis (`L4_E2E_TEST_SHEET.md`, `PROGRESS.md`, `REALITY_GATE_STATUS.md`):**
   - Menambahkan skenario uji fisik paspor Indonesia & `EF.DG2` + `PACE-GM` (**`E18`–`E18d`**) ke [`docs/work/L4_E2E_TEST_SHEET.md`](L4_E2E_TEST_SHEET.md).
   - Memperbarui [`docs/work/PROGRESS.md`](PROGRESS.md) dan [`docs/work/REALITY_GATE_STATUS.md`](REALITY_GATE_STATUS.md) dengan hasil DG2 Fase 1–6 serta keputusan jujur **GO untuk uji staging hardware / NO-GO untuk rilis produksi** sebelum `E1–E18d` lulus di perangkat fisik.
3. **Verifikasi Build APK Staging & Suite Penuh L0/L1:**
   - APK rilis staging (`build/app/outputs/flutter-apk/app-release.apk`, `111.1MB` / `106M`) selesai dibangun dan lulus **semua 6 cek `tools/check_apk_release.sh`**.
   - `tools/reality_guard.sh` lulus **13/13 HIJAU**, audit grep privasi R9 di `lib/src/core/services/` = **0 hit**, `flutter analyze --no-fatal-warnings --no-fatal-infos lib/` = **0 error**, dan seluruh **290/290 test** lulus.
4. **Pencatatan Jujur Kegagalan Pemenuhan L4 Hardware (§6.3):**
   - Uji lapangan L4 tidak dipalsukan: pengecekan langsung membuktikan `adb devices` kosong (`0` perangkat Android), tidak ada e-Paspor RI fisik, dan container staging stack (`docker-compose.staging.yml`) tidak berjalan pada host ini.

---

## 2. MATRIKS EVALUASI KPI FASE 6 (JUJUR / TANPA FAKE PASS)

| # | KPI Fase 6 (`RENCANA_KERJA_VERIFIKASI_CHIP_PASPOR_DG2.md`) | Level | Status | Bukti & Penyebab (Jika Gagal/Terblokir) |
| :--- | :--- | :--- | :--- | :--- |
| **1** | `bash tools/reality_guard.sh` → **13/13 PASS** (§6.1 #1) | L0 | ✅ **LULUS** | Dijalankan setelah edit terakhir: exit code `0`, semua 13 aturan `[PASS]` (`🎉 [REALITY GUARD HIJAU]`). |
| **2** | `flutter analyze lib/` → **0 errors** (§6.1 #2) | L0 | ✅ **LULUS** | `flutter analyze --no-fatal-warnings --no-fatal-infos lib/` → exit code `0`, **0 error** (`87` issue info/warning pra-existing di file lain). |
| **3** | Pembaruan Check 6 `tools/check_apk_release.sh` (`PRIVATE KEY` vs `CERTIFICATE`) + Check 3 izin `NFC` (§6.1 #3) | L0 / Tooling | ✅ **LULUS** | Check 3 kini mewajibkan `android.permission.INTERNET`, `CAMERA`, dan `NFC`. Check 6 memeriksa `-----BEGIN ([A-Z0-9 ]+ )?PRIVATE KEY-----` sehingga sertifikat CSCA `.pem` publik tidak memicu *false warning*. |
| **4** | Build APK release staging & lulus semua 6 cek `tools/check_apk_release.sh` (§6.1 #4) | L0 / Build | ✅ **LULUS** | `flutter build apk --release --dart-define-from-file=env/staging.json` selesai dalam `82.5s` (`111.1MB`); `check_apk_release.sh` exit code `0` dengan 6/6 cek `[PASS]` (tanpa `.env`, tanpa loopback, izin `INTERNET`/`CAMERA`/`NFC` terkonfirmasi `aapt`, tanpa `cleartextTraffic=true`, DEX bersih, assets bebas `PRIVATE KEY`). |
| **5** | Audit grep privasi **R9** pada layanan jaringan (§6.1 #5) | L0 | ✅ **LULUS** | Grep `rawDg2|faceImageBytes|displayableFaceImageBytes|PassportPhotoStorageService` pada `lib/src/core/services/` menghasilkan **0 hit** (`R9_CLEAN`). |
| **6** | Suite Uji Unit & Widget Otomatis lengkap: NFC `DG1/DG2/JP2/PA/PACE` (`phase8_nfc_passive_auth_test.dart`), UI (`phase8_nfc_widget_test.dart`), & Lintas Fase (`phase10_cross_cutting_test.dart`) (§6.2) | L1 | ✅ **LULUS (290/290)** | `flutter test` → exit code `0`, **290/290 test lulus** (`60/60` unit/kripto/protokol NFC Fase 1–5 + `13/13` widget test Fase 4/8 + `36/36` cross-cutting Phase 10 + seluruh fase lainnya). |
| **7** | Pembaruan `L4_E2E_TEST_SHEET.md`, `PROGRESS.md`, dan `REALITY_GATE_STATUS.md` (§6.3) | L0 / Docs | ✅ **LULUS** | `L4_E2E_TEST_SHEET.md` v1.1 memuat prosedur `E18`–`E18d`; `PROGRESS.md` & `REALITY_GATE_STATUS.md` memuat status aktual Fase 1–6. |
| **8** | **Uji Lapangan Fisik L4:** ≥ 2 HP Android ber-NFC + ≥ 2 e-Paspor RI fisik + staging stack aktif (`E1–E18d`) (§6.3) | L4 | ❌ **GAGAL TERPENUHI / TERBLOKIR HARDWARE** | **Penyebab teramati:** (1) `adb devices` = kosong (`0` perangkat Android terpasang); (2) tidak tersedia buku **e-Paspor RI fisik** di server Linux headless ini; (3) `docker ps` menunjukkan container staging (`besu` / `ezsign-core` dari `docker-compose.staging.yml`) tidak berjalan aktif. Karena syarat fisik & lingkungan staging tidak ada, seluruh baris `E1–E18d` tetap `⬜` dan keputusan rilis produksi wajib **NO-GO**. |

---

## 3. RINCIAN PERUBAHAN TEKNIS FILE FASE 6

1. [`tools/check_apk_release.sh`](../../tools/check_apk_release.sh)
   - Memindahkan `android.permission.NFC` ke loop izin wajib Check 3 (`FAIL` jika absen).
   - Memperbarui Check 6 agar memindai blok `-----BEGIN ([A-Z0-9 ]+ )?PRIVATE KEY-----` dengan status `[FAIL]` apabila ditemukan, sedangkan sertifikat X.509 publik (`-----BEGIN CERTIFICATE-----`) di `assets/certs/csca/` diizinkan.
2. [`docs/work/L4_E2E_TEST_SHEET.md`](L4_E2E_TEST_SHEET.md)
   - Memperbarui versi ke **v1.1** dengan rincian **`E18`** (pembacaan `EF.DG2` + PA + persistensi foto profil pasca *kill app* pada e-Paspor RI fisik, termasuk jalur `BAC` maupun fallback `PACE-GM`), serta tiga skenario negatif fisik (**`E18b`** salah digit MRZ -> `NfcBacFailed`, **`E18c`** salah buku/swap paspor -> `NfcBacFailed`/`NfcDataMismatch`, **`E18d`** kartu dilepas di ~40% transfer `DG2` -> `NfcTagLost`).
   - Mempertahankan seluruh kotak status pada `⬜ Belum` secara jujur.
3. [`docs/work/PROGRESS.md`](PROGRESS.md)
   - Menambahkan baris progres **DG2 Fase 1–6** di tabel ringkasan dan log aktivitas bertanggal **3 Desember 2026**.
4. [`docs/work/REALITY_GATE_STATUS.md`](REALITY_GATE_STATUS.md)
   - Mengevaluasi ulang seluruh 18 kriteria dengan menyertakan DG2 Fase 1–6 (APK release check + 290 tests + R9 privacy) dan menegaskan keputusan **Kode & APK Staging: GO untuk Uji Fisik · Rilis Produksi: NO-GO**.

---

## 4. LOG PEMERIKSAAN TERAMATI (SESUDAH EDIT TERAKHIR)

| Pemeriksaan | Perintah | Output Nyata Teramati |
| :--- | :--- | :--- |
| **Build APK Rilis Staging** | `flutter build apk --release --dart-define-from-file=env/staging.json` | Exit code `0` (`82.5s`) — `✓ Built build/app/outputs/flutter-apk/app-release.apk (111.1MB)` |
| **Inspeksi Artefak APK (L0)** | `bash tools/check_apk_release.sh build/app/outputs/flutter-apk/app-release.apk` | Exit code `0` — Check 1 (`.env` absen), Check 2 (no loopback), Check 3 (`INTERNET`, `CAMERA`, `NFC` via `aapt`), Check 4 (no `cleartextTraffic=true`), Check 5 (DEX bersih dari literal terlarang), Check 6 (no PEM `PRIVATE KEY`/secret) seluruhnya **[PASS]** (`✅ [APK CHECK LULUS]`) |
| **Reality Guard CI (L0)** | `bash tools/reality_guard.sh` | Exit code `0` — **13/13 `[PASS]`** (`🎉 [REALITY GUARD HIJAU]`) |
| **Audit Privasi R9 (L0)** | `grep -rnE "rawDg2\|faceImageBytes\|displayableFaceImageBytes\|PassportPhotoStorageService" lib/src/core/services/` | **0 hit** (`R9_CLEAN`) |
| **Analisis Statik Dart (L0)** | `flutter analyze --no-fatal-warnings --no-fatal-infos lib/` | Exit code `0` — **0 error** (`87` info/warning pra-existing lintas file) |
| **Widget Test Suite NFC (L1)** | `flutter test test/phase8_nfc_widget_test.dart` | Exit code `0` — **13/13 test lulus** |
| **Unit/Protokol NFC & DG2/PACE (L1)** | `flutter test test/phase8_nfc_passive_auth_test.dart` | Exit code `0` — **60/60 test lulus** |
| **Suite Uji Lengkap Proyek (L1)** | `flutter test` | Exit code `0` — **290/290 test lulus** |
| **Deteksi Perangkat Android & Staging Stack (L4)** | `adb devices` & `docker ps` | `adb devices` kosong (`0` device); `docker ps` tidak menjalankan container `qrypta-besu-staging`/`ezsign-core`; tidak ada e-Paspor RI fisik → **L4 TERBLOKIR HARDWARE** |

---

## 5. TINDAK LANJUT MANDATORI SEBELUM RILIS PRODUKSI

1. Nyalakan stack staging melalui `docker compose -f docker-compose.staging.yml up -d` & `bash tools/seed_staging.sh`.
2. Hubungkan minimal **2 HP Android fisik ber-NFC aktif**, pasang `build/app/outputs/flutter-apk/app-release.apk`.
3. Jalankan dan isi seluruh kolom bukti **`E1–E18d`** pada [`docs/work/L4_E2E_TEST_SHEET.md`](L4_E2E_TEST_SHEET.md) menggunakan minimal **2 buku e-Paspor RI fisik** serta verifikasi oracle `tools/verify_tx.sh`.
4. (Opsional untuk status PA `VALIDATED · GENUINE` pada paspor RI): letakkan sertifikat X.509 CSCA publik resmi Direktorat Jenderal Imigrasi RI (`.der` / `.pem`) ke folder `assets/certs/csca/`, rebuild APK, dan pastikan `tools/check_apk_release.sh` tetap lulus 6/6 cek.
