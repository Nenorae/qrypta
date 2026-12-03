# LAPORAN REKAP KERJA: MILESTONE / FASE 4 (PENYIMPANAN FOTO TERENKRIPSI LOKAL AES-256-GCM, FOTO PROFIL APLIKASI, SANITASI HARDCODE, & KEPATUHAN PRIVASI R9)

**Proyek:** Qrypta & Bali Tourist ID  
**Master Plan:** [`docs/RENCANA_KERJA_VERIFIKASI_CHIP_PASPOR_DG2.md`](../RENCANA_KERJA_VERIFIKASI_CHIP_PASPOR_DG2.md) (Fase 4, Keputusan `K-1`, Golden Rules `R1/R2/R4/R9`)  
**Branch Kerja:** `fix/real-behavior`  
**Tanggal Eksekusi:** 3 Desember 2026  
**Status Fase (L0 Static/CI, L1 Unit & Widget Suite, & Build APK Release Staging):** ✅ **LULUS (Tanpa Fake Pass)**  
**Status Pengujian Perangkat Fisik & Persistensi Kill-App Nyata (L4 Hardware `E18`):** ⚠️ **BELUM TERPENUHI / TERTUNDA** *(Tidak tersedia perangkat Android ber-NFC maupun buku e-Paspor RI fisik pada lingkungan server Linux headless ini)*

---

## 1. RINGKASAN EKSEKUTIF

Milestone / Fase 4 menuntaskan rantai implementasi `EF.DG2` dari lapisan protokol, dekoding, dan verifikasi kriptografis (Fase 1–3) ke lapisan **penyimpanan lokal terenkripsi**, **antarmuka verifikasi chip**, **foto profil aplikasi**, dan **sanitasi konfigurasi & hardcode prototipe**:

Sebelum Fase 4:
- Foto wajah chip `EF.DG2` yang berhasil didekode pada Fase 2 belum ditampilkan pada `PassiveAuthStepView`, belum dirujuk pada `LivenessStepView`, belum dirinci pada `PkiSecurityModal`, dan tidak disimpan setelah proses verifikasi selesai.
- Belum ada vault terenkripsi lokal (`PassportPhotoStorageService`) maupun provider Riverpod untuk mengelola siklus hidup foto profil paspor (`savePhoto`, `loadPhoto`, `hasPhoto`, `deletePhoto`).
- `BtidCardWidget` (`TabHome`, `TabId`, `BtidIssuedScreen`) dan `TabProfile._buildProfileHeader` masih menampilkan ikon statis `Icons.person_rounded` / `Icons.verified_user_rounded`.
- Masih tersisa sejumlah nilai *hardcoded* peninggalan prototipe UK: `'HM Passport Office (UK CSCA Anchor)'` di `TabId._showSecurityDetails`, bendera `'🇬🇧'`, label `'VERIFIED VISITOR • PASSPORT AUTHENTICATED'`, serta dialog SIM `'United Kingdom (DVLA)'` di `TabProfile`.
- `android/app/src/main/AndroidManifest.xml` memiliki perubahan lokal `android:usesCleartextTraffic="true"` dan `android:networkSecurityConfig="@xml/network_security_config"` yang melanggar aturan build rilis (Check 4 `tools/check_apk_release.sh`).

Melalui eksekusi Fase 4:
1. Dibangun **`PassportPhotoStorageService`** berbasis **AES-256-GCM** (`pointycastle`) dengan kunci 256-bit `Random.secure()` di `FlutterSecureStorage` dan berkas terenkripsi `vault/passport_profile.enc`, terhubung ke Riverpod (`passportPhotoStorageProvider`, `localPassportPhotoProvider`) dan pembersihan otomatis saat `BtidCredentialNotifier.clearCredential()`.
2. Diperbarui seluruh alur verifikasi dan penerbitan (`NfcStepView`, `PassiveAuthStepView`, `PkiSecurityModal`, `LivenessStepView`, `PassportVerificationFlowScreen`, `BtidIssuedScreen`) serta kartu/profil aplikasi (`BtidCardWidget`, `TabHome`, `TabId`, `TabProfile`) secara jujur dan bebas *fake pass* (R1, R4, R9).
3. Dihapus seluruh hardcode UK prototipe di `TabId` / `TabProfile` dan dibersihkan konfigurasi cleartext di `AndroidManifest.xml` utama sehingga `flutter build apk --release` dan `tools/check_apk_release.sh` lulus penuh.
4. Ditemukan dan diperbaiki pula bug layout Flutter pada [`security_group.dart`](../../lib/src/features/profile/presentation/widgets/security_group.dart) (penambahan `Material(type: MaterialType.transparency)` agar `ListTile` di dalam `Container` berlatar tidak memicu *framework assertion* saat dirender).

---

## 2. MATRIKS EVALUASI KPI FASE 4 (JUJUR / TANPA FAKE PASS)

| # | KPI Fase 4 (`RENCANA_KERJA_VERIFIKASI_CHIP_PASPOR_DG2.md`) | Level | Status | Bukti & Catatan Jujur |
| :- | :--- | :--- | :--- | :--- |
| **1** | `PassportPhotoStorageService` (AES-256-GCM lokal, kunci 256-bit di `FlutterSecureStorage`, tanpa file polos di disk, hapus pada `clearCredential()`) | L1 | ✅ **LULUS** | Teruji roundtrip AES-256-GCM pada file `vault/passport_profile.enc`: byte di disk tidak mengandung magic JPEG (`FF D8 FF`) maupun PNG (`89 50 4E 47`), modifikasi 1 byte ciphertext ditolak (`ValidationFailure`), input kosong ditolak, dan `BtidCredentialNotifier.clearCredential()` menghapus berkas vault beserta kunci AES-nya. |
| **2** | Integrasi alur `PassportVerificationFlowScreen` -> `BtidIssuedScreen` -> `BtidCredentialModel.passportAuthSummary` & kepatuhan privasi Golden Rule **R9** | L0 / L1 | ✅ **LULUS** | `BtidCredentialModel` menyimpan metadata non-PII `PassportAuthSummary` (opsional, kompatibel mundur). Widget test `BtidIssuedScreen` + unit test `BtidIssuanceService` membuktikan foto tersimpan lokal terenkripsi dan payload HTTP ke `/credentials/btid` serta `/verify-identity` **tidak pernah** mengandung byte foto DG2 maupun MRZ mentah. Grep di `lib/src/core/services/` = 0 hit. |
| **3** | UI Verifikasi Chip: `NfcStepView` (progres DG2 KB & diagnostik `NfcPaceRequired`), `PassiveAuthStepView` (foto `DG2`, `DG1/DG2 Hash ✅`, fallback jujur `faceDecodeError`, 4-node PKI, `UNVERIFIED_NO_TRUST_ANCHOR`), `PkiSecurityModal` (rincian DG2 tanpa overflow), & `LivenessStepView` (thumbnail referensi `DG2` + lencana tetap `SIMULASI / DEMO` R4) | L1 | ✅ **LULUS** | Seluruh skenario positif dan negatif widget test lulus tanpa exception atau overflow (`tester.takeException() == null`), termasuk fallback jujur tanpa avatar palsu saat `faceDecodeError != null` dan `UNVERIFIED_NO_TRUST_ANCHOR`. |
| **4** | Foto profil di `BtidCardWidget` (full & mini), `TabHome`, `TabId`, & `TabProfile` + eliminasi hardcode UK (`HM Passport Office`, `🇬🇧`, `VERIFIED VISITOR`, `United Kingdom (DVLA)`) | L0 / L1 | ✅ **LULUS** | `BtidCardWidget` merender `Image.memory` (58×58 full, 44×44 mini) dengan fallback ikon saat kosong; `TabProfile` menampilkan foto terenkripsi + pratinjau dialog, bendera negara dinamis (`IDN` -> `🇮🇩`), status badge sesuai `passportAuthSummary`, dan info IDP dinamis; `TabId._showSecurityDetails` menampilkan `passportAuthSummary`. Grep hardcode di `lib/` = 0 hit. |
| **5** | Sanitasi `AndroidManifest.xml` utama (hapus `usesCleartextTraffic="true"`), build APK release staging (`assembleRelease` + R8), & lolos `tools/check_apk_release.sh` Check 4 | L0 / Build | ✅ **LULUS** | `flutter build apk --release --dart-define-from-file=env/staging.json` selesai (`111.0MB`, `181.4s`) dan `tools/check_apk_release.sh` lulus exit code `0` (Check 1–5 PASS termasuk Check 4 cleartext manifest PASS; lihat catatan Check 6 pra-existing di §5). |
| **6** | Reality Guard CI (`tools/reality_guard.sh`), Analisis Statik Dart (`flutter analyze lib/`), & Regresi Test Suite (`flutter test`) | L0 / L1 | ✅ **LULUS (285/285)** | `reality_guard.sh` **13/13 HIJAU**; `flutter analyze --no-fatal-warnings --no-fatal-infos lib/` = **0 errors** (`86` issue pra-existing, turun dari `88` pada Fase 3); `flutter test` = **285/285 lulus** (+13 test baru Fase 4: 5 unit test + 8 widget test). |
| **7** | Uji lapangan perangkat Android ber-NFC + e-Paspor RI fisik & persistensi foto profil setelah *kill app* (`L4 E18`) | L4 | ❌ / ⚠️ **BELUM DIUJI (TERBLOKIR HARDWARE)** | **Penyebab:** Lingkungan eksekusi adalah server Linux headless tanpa HP Android ber-NFC terpasang dan tanpa buku e-Paspor RI fisik. Sesuai aturan anti-fake-pass, KPI L4 tidak boleh ditandai lulus sebelum uji fisik dijalankan. |

---

## 3. RINCIAN PERUBAHAN TEKNIS PER FILE

### 3.1 Vault Foto Terenkripsi Lokal & Provider
1. [`lib/src/features/authentication/data/nfc/passport_photo_storage_service.dart`](../../lib/src/features/authentication/data/nfc/passport_photo_storage_service.dart) *(Baru)*
   - Mendefinisikan kontrak `PassportPhotoKeyStore` dan implementasi `SecureStoragePhotoKeyStore` berbasis `FlutterSecureStorage` (key `'passport_photo_aes_key_v1'`).
   - `PassportPhotoStorageService`:
     - `savePhoto(Uint8List)`: menolak byte kosong (`ValidationFailure`), membangkitkan master key 256-bit via `Random.secure()` jika belum ada, membangkitkan nonce 12-byte unik per penyimpanan, mengenkripsi dengan `GCMBlockCipher(AESEngine())` (tag 128-bit), dan menulis `[magic 'QPV1' (4B) | nonce (12B) | ciphertext + GCM tag]` ke `<appDocs>/vault/passport_profile.enc` tanpa meninggalkan file gambar polos di disk.
     - `loadPhoto()`: mengembalikan `null` bila file belum ada, memvalidasi header & panjang minimum, mendekripsi AEAD AES-256-GCM ke RAM, dan melempar `ValidationFailure` jika tag autentikasi gagal/kunci hilang (R1).
     - `hasPhoto()` & `deletePhoto()`: memeriksa keberadaan vault + kunci serta menghapus keduanya saat kredensial dibersihkan.
2. [`lib/src/core/data/models/btid_credential_model.dart`](../../lib/src/core/data/models/btid_credential_model.dart)
   - Menambahkan kelas metadata non-PII `PassportAuthSummary` (`issuingCountry`, `paStatus`, `dscSerial`, `cscaCountry`, `dscSubject`, `dg1Matched`, `dg2Matched`, serta getter `displayAuthorityLabel`).
   - Menambahkan properti opsional `passportAuthSummary` pada `BtidCredentialModel` beserta dukungan `copyWith()`, `toJson()`, dan `fromJson()` yang tetap kompatibel dengan kredensial lama.
3. [`lib/src/features/authentication/presentation/providers/btid_provider.dart`](../../lib/src/features/authentication/presentation/providers/btid_provider.dart)
   - Menambahkan `passportPhotoStorageProvider` dan `localPassportPhotoProvider` (`FutureProvider<Uint8List?>` yang reaktif terhadap `btidCredentialProvider`).
   - Menyuntikkan `PassportPhotoStorageService` ke `BtidCredentialNotifier` (tetap opsional untuk kompatibilitas subclass test) dan memanggil `deletePhoto()` beserta pembersihan Hive & `SharedPreferences` pada `clearCredential()`.

### 3.2 Alur Verifikasi Chip & Penerbitan BTID
4. [`lib/src/features/authentication/presentation/widgets/passport_flow/nfc_step_view.dart`](../../lib/src/features/authentication/presentation/widgets/passport_flow/nfc_step_view.dart)
   - Menambahkan parameter opsional `nfcStage` dan `nfcFailure`.
   - Menampilkan lencana `'EF.DG2 · Portrait Photo Transfer'` saat `NfcReadStage.readingDg2` bersama pesan progres KB real-time.
   - Menampilkan kartu diagnostik `'PACE / SAC Protocol Required'` saat menerima kegagalan `NfcPaceRequired`.
5. [`lib/src/features/authentication/presentation/widgets/passport_flow/passive_auth_step_view.dart`](../../lib/src/features/authentication/presentation/widgets/passport_flow/passive_auth_step_view.dart)
   - Menambahkan kartu **Passport Chip Verification Proof** (`Key('passport_chip_verification_proof_card')`) di atas rantai PKI 4-node:
     - Merender foto wajah asli `DG2` via `Image.memory` (rasio portrait `72×96`), atau panel diagnostik jujur `'Decode Error'` + banner `dg2_decode_diagnostic_banner` bila `faceDecodeError != null` (tanpa ikon avatar palsu).
     - Menampilkan biodata `DG1`, badge format (`JPEG` / `JPEG 2000 -> PNG`), ukuran KB `DG2`, dimensi piksel, durasi baca, lencana `DG1 Hash ✅/❌` & `DG2 Hash ✅/❌`, dan status PA jujur (`CHIP VERIFIED · GENUINE` vs `UNVERIFIED_NO_TRUST_ANCHOR`).
   - Memperbarui node ke-2 rantai PKI agar menampilkan `'DG1 & DG2 hashes matched SOD (...)'` bila kedua Data Group terverifikasi (dengan kompatibilitas penuh bagi test lama yang hanya menguji DG1), dan node ke-4 agar menyertakan label `UNVERIFIED_NO_TRUST_ANCHOR`.
6. [`lib/src/features/authentication/presentation/widgets/passport_flow/pki_security_modal.dart`](../../lib/src/features/authentication/presentation/widgets/passport_flow/pki_security_modal.dart)
   - Menambahkan parameter opsional `chipData` pada `PkiSecurityModal` dan `PkiSecurityModal.show(...)`.
   - Menambahkan baris `LDS Version`, `Data Groups Present`, `DG1 Hash Status`, `DG2 Hash Status`, `DG2 Format & Size`, dan `Read Duration` tanpa overflow.
7. [`lib/src/features/authentication/presentation/widgets/passport_flow/liveness_step_view.dart`](../../lib/src/features/authentication/presentation/widgets/passport_flow/liveness_step_view.dart)
   - Menambahkan parameter opsional `passportPhotoBytes` dan merender kartu referensi kecil `'Foto Chip Paspor (DG2)'` (`Key('liveness_dg2_reference_card')`) di samping viewfinder simulasi menggunakan `Wrap` agar responsif, sambil mempertahankan permanen lencana `SIMULASI / DEMO`, watermark `SIMULASI`, dan teks disclaimer `Biometrik TIDAK diverifikasi` (R4).
8. [`lib/src/features/authentication/presentation/screens/passport_verification_flow_screen.dart`](../../lib/src/features/authentication/presentation/screens/passport_verification_flow_screen.dart)
   - Menyimpan `_nfcFailure`, meneruskan `nfcStage` & `nfcFailure` ke `NfcStepView`, `chipData` ke `PkiSecurityModal.show`, `passportPhotoBytes` ke `LivenessStepView`, serta meneruskan `facePhotoBytes` dan `PassportAuthSummary` ke `BtidIssuedScreen`.
9. [`lib/src/features/authentication/presentation/screens/btid_issued_screen.dart`](../../lib/src/features/authentication/presentation/screens/btid_issued_screen.dart)
   - Menerima `facePhotoBytes` & `passportAuthSummary` opsional; menyematkan `passportAuthSummary` ke kredensial lokal; menyimpan foto `DG2` terenkripsi via `passportPhotoStorageProvider.savePhoto(...)` lalu meng-invalidate `localPassportPhotoProvider` (tanpa pernah mengirim foto ke `BtidIssuanceService` maupun `VerificationTransactionService`); serta merender foto pada `BtidCardWidget`.

### 3.3 Kartu BTID, Dashboard, Profil, & Android Manifest
10. [`lib/src/features/verification/presentation/widgets/btid_card_widget.dart`](../../lib/src/features/verification/presentation/widgets/btid_card_widget.dart)
    - Menambahkan parameter opsional `profilePhotoBytes` dan merender `Image.memory` pada avatar full card (`58×58`) dan mini card (`44×44`) dengan fallback ikon default bila `null`.
11. [`lib/src/features/home/presentation/tabs/tab_home.dart`](../../lib/src/features/home/presentation/tabs/tab_home.dart)
    - Membaca `localPassportPhotoProvider` dan meneruskannya ke mini `BtidCardWidget`.
12. [`lib/src/features/home/presentation/tabs/tab_id.dart`](../../lib/src/features/home/presentation/tabs/tab_id.dart)
    - Membaca `localPassportPhotoProvider` untuk `BtidCardWidget`.
    - Mengganti string hardcoded `'HM Passport Office (UK CSCA Anchor)'` pada `_showSecurityDetails` dengan status dinamis dari `btidCred.passportAuthSummary` (`VALIDATED · GENUINE` / `UNVERIFIED_NO_TRUST_ANCHOR` / fallback jujur bila metadata belum tercatat).
13. [`lib/src/features/home/presentation/tabs/tab_profile.dart`](../../lib/src/features/home/presentation/tabs/tab_profile.dart)
    - Merender foto profil chip paspor terenkripsi lokal pada `_buildProfileHeader` dengan badge kunci, tooltip `'Foto Chip Paspor (Terenkripsi Lokal)'`, dan dialog pratinjau penuh saat ditekan.
    - Menghapus bendera statis `'🇬🇧'` dan menggantinya dengan pemetaan dinamis kode negara ICAO alpha-3/alpha-2 (`_countryFlagEmoji`, mis. `IDN` -> `🇮🇩`).
    - Mengganti label statis `'VERIFIED VISITOR • PASSPORT AUTHENTICATED'` dan dialog `'Driving Credential Status'` (`'United Kingdom (DVLA)'`) dengan metadata jujur sesuai kredensial aktif.
14. [`lib/src/features/profile/presentation/widgets/security_group.dart`](../../lib/src/features/profile/presentation/widgets/security_group.dart)
    - Membungkus `Column` di `_buildGroupContainer` dengan `Material(type: MaterialType.transparency)` untuk memperbaiki assertion framework Flutter terkait `ListTile` di dalam `Container` berwarna.
15. [`android/app/src/main/AndroidManifest.xml`](../../android/app/src/main/AndroidManifest.xml)
    - Menghapus `android:usesCleartextTraffic="true"` dan `android:networkSecurityConfig="@xml/network_security_config"` dari manifest utama agar build rilis mematuhi kebijakan jaringan aman (konfigurasi cleartext debug tetap terisolasi di `android/app/src/debug/AndroidManifest.xml`).

### 3.4 Pengujian Unit & Widget Fase 4
16. [`test/phase8_nfc_passive_auth_test.dart`](../../test/phase8_nfc_passive_auth_test.dart)
    - Menambahkan **5 unit test** pada group `'Fase 4: Encrypted Local Photo Vault, Credential Summary & R9 Privacy (Level L1)'` (roundtrip AES-256-GCM, opaqueness di disk, deteksi tamper 1-byte, penolakan byte kosong, `clearCredential()` menghapus foto, serialisasi `PassportAuthSummary`, dan audit payload `BtidIssuanceService` bebas foto DG2 & raw MRZ).
17. [`test/phase8_nfc_widget_test.dart`](../../test/phase8_nfc_widget_test.dart)
    - Menambahkan **8 widget test** pada group `'Fase 4: DG2 Chip Photo UI, Security Modal, Profile Integration & Sanitization (Level L1)'` (`PassiveAuthStepView` dengan foto JPEG & `PkiSecurityModal`, fallback diagnostik `faceDecodeError` + `UNVERIFIED_NO_TRUST_ANCHOR`, `NfcStepView` transfer DG2 & `NfcPaceRequired`, `LivenessStepView` thumbnail DG2 + lencana SIMULASI, `BtidCardWidget` full & mini, `TabProfile` & `TabId` bebas hardcode UK, `TabHome` mini card, serta alur penuh `BtidIssuedScreen` + vault AES + R9).

---

## 4. BUKTI VERIFIKASI EKSEKUSI (SETELAH EDIT KODE TERAKHIR)

Seluruh perintah verifikasi di bawah ini dijalankan **setelah edit kode terakhir**:

1. **Audit Grep Kebersihan Hardcode & Privasi R9:**
   ```bash
   rg -n "rawDg2|faceImageBytes|displayableFaceImageBytes|PassportPhotoStorageService" lib/src/core/services/
   rg -n "HM Passport Office|United Kingdom \(DVLA\)|VERIFIED VISITOR" lib/
   ```
   *Hasil:* Kedua perintah mengembalikan **0 hits**.

2. **Analisis Statik Dart (`lib/`):**
   ```bash
   flutter analyze --no-fatal-warnings --no-fatal-infos lib/
   ```
   *Hasil:* Exit code `0` — **0 errors** (`86 issues found` pra-existing pada berkas lain, turun dari `88` pada Fase 3).

3. **Reality Guard CI (`tools/reality_guard.sh`):**
   ```bash
   bash tools/reality_guard.sh
   ```
   *Hasil:* Exit code `0` — **13/13 PASS** (`🎉 [REALITY GUARD HIJAU] Seluruh kode mematuhi Golden Rules integritas.`).

4. **Seluruh Test Suite Proyek (`flutter test`):**
   ```bash
   flutter test
   ```
   *Hasil:* Exit code `0` — `00:08 +285: All tests passed!` (**285/285 lulus**, bertambah +13 test baru dari 272 pada Fase 3; 0 failed, 0 skipped).

5. **Build APK Release Staging (dengan R8 & OpenJPEG JNI) + APK Release Check:**
   ```bash
   flutter build apk --release --dart-define-from-file=env/staging.json
   bash tools/check_apk_release.sh build/app/outputs/flutter-apk/app-release.apk
   ```
   *Hasil:*
   - `assembleRelease`: `✓ Built build/app/outputs/flutter-apk/app-release.apk (111.0MB)` (`181.4s`).
   - `check_apk_release.sh`: Exit code `0` (`✅ [APK CHECK LULUS] Artefak APK rilis memenuhi standar kepatuhan.`) — Check 1 (`.env`), Check 2 (loopback assets), Check 3 (`INTERNET`, `CAMERA`, `NFC`), Check 4 (`AndroidManifest.xml` bebas `cleartextTraffic=true`), dan Check 5 (DEX literals) seluruhnya **PASS**.

---

## 5. CATATAN GAP JUJUR & LANGKAH BERIKUTNYA

1. **Gap Terbuka / Catatan Jujur Pasca-Fase 4:**
   - **Pengujian Perangkat Fisik Android NFC + e-Paspor RI (`L4 E18`):** Pembacaan chip e-Paspor Indonesia fisik, dekode JNI `libopenjp2` riil pada perangkat Android, tampilan visual foto diri yang identik dengan buku paspor fisik, serta uji persistensi foto profil pasca *kill app* belum dijalankan karena belum tersedia perangkat Android NFC & buku paspor fisik pada lingkungan server headless ini.
   - **Check 6 `tools/check_apk_release.sh` (Peringatan Non-Blokir Pra-Existing):** Pada eksekusi `check_apk_release.sh`, Check 6 mencetak `⚠️ [WARN] Potensi secret '-----BEGIN' ditemukan di assets!` karena berkas dokumentasi [`assets/certs/csca/README.md`](../../assets/certs/csca/README.md) (yang dibuat pada Fase 3) memuat contoh string PEM publik `-----BEGIN CERTIFICATE-----`. Pembaruan pola Check 6 agar spesifik mendeteksi `-----BEGIN .*PRIVATE KEY` merupakan bagian dari **Fase 6 (§6.1 poin 3)** pada master plan.
   - **Catatan Working Tree:** Berkas untracked `android/app/src/main/res/xml/network_security_config.xml` masih ada secara lokal dari sebelum Fase 4, namun tidak lagi direferensikan oleh `android/app/src/main/AndroidManifest.xml`.
2. **Langkah Lanjutan (Sesuai Master Plan):**
   - Menuntaskan **Fase 6.1 & 6.2** (pembaruan heuristik Check 6 `tools/check_apk_release.sh`, pembaruan `PROGRESS.md` / `REALITY_GATE_STATUS.md` / `L4_E2E_TEST_SHEET.md` skenario `E18`) serta **Fase 6.3 (Uji L4 Fisik)** pada minimal 2 HP Android ber-NFC dengan e-Paspor RI fisik (dan **Fase 5 kondisional `PACE-GM`** hanya bila hasil uji fisik L4 memicu `NfcPaceRequired`).
