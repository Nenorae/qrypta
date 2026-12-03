# LAPORAN REKAP KERJA: FASE 2 (PARSER `EF.DG2` ICAO 9303 / ISO 19794-5 & DECODER DUAL-FORMAT JPEG + JPEG 2000)

**Proyek:** Qrypta & Bali Tourist ID  
**Master Plan:** [`docs/RENCANA_KERJA_VERIFIKASI_CHIP_PASPOR_DG2.md`](../RENCANA_KERJA_VERIFIKASI_CHIP_PASPOR_DG2.md) (Fase 2, K-2)  
**Branch Kerja:** `fix/real-behavior`  
**Tanggal Eksekusi:** 3 Desember 2026  
**Status Fase (L0 Static/CI, L1 Unit/End-to-End Mock BAC+SM, & Kompilasi Kotlin Android):** ✅ **LULUS (Tanpa Fake Pass)**  
**Status Pengujian Native OpenJPEG Runtime, R8 Release Shrink, & Perangkat Fisik (L4 Hardware):** ⚠️ **BELUM DIUJI / TERTUNDA** *(Kompilasi Kotlin Debug & Release berhasil, namun eksekusi runtime JNI `JP2Decoder` pada emulator/perangkat Android serta pembacaan chip e-Paspor RI fisik belum dijalankan)*

---

## 1. RINGKASAN EKSEKUTIF

Fase 2 menghubungkan hasil pembacaan byte mentah `EF.DG2` dari Fase 1 menjadi ekstraksi payload foto wajah biometrik terstruktur sesuai standar **ICAO Doc 9303 Part 10** & **ISO/IEC 19794-5** (`FAC\0`), diikuti dekoding dual-format untuk **JPEG** (langsung via `dart:ui`) dan **JPEG 2000 (`.jp2` / `.j2k`)** melalui bridge native Android **OpenJPEG** (`io.github.michaldvorak-gemalto:jp2-android:1.1.0`).

Secara jujur dan ketat sesuai prinsip *Zero Fake Pass*:
- Apabila struktur TLV `0x75 -> 0x7F61 -> 0x7F60 -> 0x5F2E/0x7F2E` atau header ISO 19794-5 (`FAC\0`) rusak, `Dg2Parser.parse` melempar `ValidationFailure` eksplisit.
- Apabila payload JPEG korup atau channel dekoder native JPEG 2000 tidak tersedia di environment uji headless, `PassportImageDecoder.decode` **tidak pernah menghasilkan gambar placeholder palsu**, melainkan mengembalikan `decodeSupported = false`, `displayableBytes = null`, dan mengisi `decodeError` secara eksplisit di `PassportChipData.faceDecodeError`.
- Mematuhi **Golden Rule R9**, `PassportChipData.toJson()` hanya mengekspor metadata non-PII (`dg2ByteLength`, `faceImageFormat`, `hasDisplayableFacePhoto`, `faceWidth`, `faceHeight`, `faceDecodeError`) dan tidak pernah membocorkan byte gambar mentah/hasil dekode.

---

## 2. MATRIKS EVALUASI KPI FASE 2 (TANPA FAKE PASS)

| # | KPI Fase 2 (`RENCANA_KERJA_VERIFIKASI_CHIP_PASPOR_DG2.md`) | Level | Hasil Aktual | Bukti & Catatan Jujur |
| :- | :--- | :--- | :--- | :--- |
| **1** | Parser BER-TLV `EF.DG2` (`0x75 -> 0x7F61 -> 0x7F60 -> 0x5F2E/0x7F2E`) & seleksi template wajah via BHT `0xA1 / 0x81 = 0x02` | L1 | ✅ **LULUS** | `Dg2Parser.parse` teruji pada tag primitive `0x5F2E`, constructed `0x7F2E`, dan pemilihan template wajah (`0x02`) saat berdampingan dengan template non-wajah (`0x08`). |
| **2** | Parser header ISO/IEC 19794-5 (`FAC\0`, `numFeaturePoints × 8`, `Image Information Block`) & deteksi magic bytes (`JPEG`, `JP2`, `J2K`) | L1 | ✅ **LULUS** | Teruji mem-parsing dimensi (`16x16`, `320x400`), `numFeaturePoints = 3` (skip `24` byte feature points), magic JPEG `FF D8 FF`, JP2 `00 00 00 0C 6A 50 20 20`, J2K `FF 4F FF 51`, serta menolak magic rusak & payload tak dikenal dengan `ValidationFailure`. |
| **3** | Validasi JPEG nyata melalui `dart:ui` (`ui.instantiateImageCodec`) & penolakan jujur atas JPEG korup tanpa placeholder | L1 | ✅ **LULUS** | Teruji mendekode fixture JPEG valid `16x16` dengan `width == 16`, `height == 16`, `isReadyToDisplay == true`; JPEG korup menghasilkan `decodeSupported == false`, `displayableBytes == null`, dan `decodeError != null`. |
| **4** | Kontrak `MethodChannel('com.example.qrypta/passport_image')` (`decodeJpeg2000ToPng`), injeksi `Jpeg2000PlatformDecoder`, & penanganan `MissingPluginException` | L1 | ✅ **LULUS** | Teruji via mock binary messenger untuk method/payload channel, `PassportImageDecoder` memvalidasi PNG output JP2 via `dart:ui`, dan menangani ketiadaan plugin native tanpa crash. |
| **5** | Integrasi ke `PassportChipData` & `NfcPassportService.readPassport()` + proteksi privasi `toJson()` (Golden Rule R9) | L1 | ✅ **LULUS** | Teruji end-to-end BAC + SM membaca JPEG `15 KB` (`hasDisplayableFacePhoto == true`, `16x16`) dan JP2 (berhasil dengan decoder injeksi, gagal jujur saat plugin tak tersedia tanpa menggagalkan `rawDg2`/`passiveAuth`), serta `toJson()` bebas byte foto. |
| **6** | Implementasi Kotlin native Android OpenJPEG (`jp2-android:1.1.0`), registrasi `MainActivity`, & aturan `-keep` ProGuard/R8 | Build Kotlin | ✅ **KOMPILASI LULUS** | `:app:compileDebugKotlin` (**BUILD SUCCESSFUL**, 1m 4s) dan `:app:compileReleaseKotlin` (**BUILD SUCCESSFUL**, 37s) berhasil mengunduh & mengompilasi dependensi `io.github.michaldvorak-gemalto:jp2-android:1.1.0`. |
| **7** | Analisis Statik Dart, Reality Guard CI (`tools/reality_guard.sh`), & seluruh regression test suite (`flutter test`) | L0 / L1 | ✅ **LULUS (266/266)** | `flutter analyze` 4 file target Fase 2 = **0 issues**; `flutter analyze lib/` = **86 issues pre-existing, 0 issues baru**; `reality_guard.sh` = **13/13 HIJAU**; `flutter test` = **266/266 lulus** (+11 test baru Fase 2). |
| **8** | Eksekusi runtime JNI `JP2Decoder` pada APK Android nyata (`flutter build apk --release` R8 full shrink + decode foto JP2 pada emulator/HP Android & chip e-Paspor RI fisik) | L3 / L4 | ❌ / ⚠️ **BELUM DIUJI** | **Penyebab:** Lingkungan server Linux headless saat ini tidak terhubung ke perangkat Android/emulator ber-NFC maupun paspor elektronik RI fisik, serta build APK penuh (`assembleRelease` / R8 shrink) belum dijalankan di fase ini (baru sebatas kompilasi Kotlin release `:app:compileReleaseKotlin`). |

---

## 3. RINCIAN PERUBAHAN TEKNIS PER FILE

### 3.1 Dart Layer — Parser & Decoder `EF.DG2`
1. [`lib/src/features/authentication/data/nfc/dg2_parser.dart`](../../lib/src/features/authentication/data/nfc/dg2_parser.dart) *(Baru)*
   - Enum `PassportFaceImageFormat`: `jpeg`, `jpeg2000Jp2`, `jpeg2000Codestream`, `unknown` dengan properti `label` dan `isJpeg2000`.
   - Model `ParsedDg2`: `rawImageBytes`, `imageFormat`, `width`, `height`, `bdbSizeBytes`, `imageDataTypeCode`.
   - `Dg2Parser.parse(Uint8List rawDg2)`:
     - Memvalidasi wrapper Tag `0x75`, menelusuri `0x7F61` -> `0x7F60` (dengan toleransi `0x7F60` langsung di bawah `0x75`), memprioritaskan template wajah melalui Biometric Header Template `0xA1 -> 0x81 = 0x02`, dan membaca BDB dari Tag `0x5F2E` atau `0x7F2E`.
     - Memvalidasi BDB minimal `46` byte, magic `FAC\0`, menghitung `imageInfoOffset = 34 + (numFeaturePoints * 8)` dan `imageDataOffset = imageInfoOffset + 12`, lalu mengekstrak `imageDataTypeCode`, `width`, dan `height`.
     - Memvalidasi format gambar melalui magic bytes deterministik (`detectImageFormat`), termasuk toleransi offset vendor di dalam BDB setelah `FAC\0` terkonfirmasi (`_findImageMagicOffset`). Melempar `ValidationFailure` pada payload tidak sah.
2. [`lib/src/features/authentication/data/nfc/passport_image_decoder.dart`](../../lib/src/features/authentication/data/nfc/passport_image_decoder.dart) *(Baru)*
   - Kontrak `Jpeg2000PlatformDecoder` dan implementasi `MethodChannelJpeg2000Decoder` pada channel `'com.example.qrypta/passport_image'` (`decodeJpeg2000ToPng`).
   - Model `DecodedPassportPhoto` (`displayableBytes`, `sourceFormat`, `width`, `height`, `decodeSupported`, `decodeError`, getter `isReadyToDisplay`).
   - `PassportImageDecoder.decode(ParsedDg2)`:
     - Untuk `jpeg`: memvalidasi integritas & membaca dimensi aktual via `ui.instantiateImageCodec` + `getNextFrame()` (memastikan frame & codec di-`dispose()` di `finally`).
     - Untuk `jpeg2000Jp2` / `jpeg2000Codestream`: memanggil `Jpeg2000PlatformDecoder.decodeToPng(...)` dan memverifikasi hasil PNG via `ui.instantiateImageCodec`.
     - Seluruh kegagalan (`MissingPluginException`, `PlatformException`, codec error) dikembalikan sebagai status gagal terstruktur tanpa gambar pengganti palsu.

### 3.2 Dart Layer — Model & Integrasi Layanan NFC
3. [`lib/src/features/authentication/domain/models/nfc_passport_models.dart`](../../lib/src/features/authentication/domain/models/nfc_passport_models.dart)
   - Menambahkan properti `rawFaceImageBytes`, `displayableFaceImageBytes`, `faceImageFormat` (default `PassportFaceImageFormat.unknown`), `faceWidth`, `faceHeight`, `faceDecodeError`, serta getter `hasDisplayableFacePhoto` pada `PassportChipData`.
   - Memperbarui `toJson()` untuk hanya mencantumkan metadata non-PII (`faceImageFormat`, `hasDisplayableFacePhoto`, `faceWidth`, `faceHeight`, `faceDecodeError`) tanpa membocorkan byte gambar.
4. [`lib/src/features/authentication/data/nfc/nfc_passport_service.dart`](../../lib/src/features/authentication/data/nfc/nfc_passport_service.dart)
   - Menambahkan injeksi opsional `PassportImageDecoder? imageDecoder` di konstruktor `NfcPassportService`.
   - Pada `readPassport()`: setelah `EF.DG2` terbaca, menjalankan `Dg2Parser.parse(dg2Bytes)` diikuti `await _imageDecoder.decode(parsedDg2)` sambil melaporkan status `NfcReadStage.readingDg2` (`'Decoding passport portrait photo (DG2)...'`), lalu mengisi properti foto pada `PassportChipData`.

### 3.3 Android Native Layer — OpenJPEG Decoder Bridge & ProGuard
5. [`android/app/build.gradle.kts`](../../android/app/build.gradle.kts)
   - Menambahkan blok `dependencies { implementation("io.github.michaldvorak-gemalto:jp2-android:1.1.0") }` (OpenJPEG JNI untuk `.jp2` dan `.j2k`).
6. [`android/app/proguard-rules.pro`](../../android/app/proguard-rules.pro)
   - Menambahkan aturan `-keep` untuk kelas, member native, dan subclass `com.gemalto.jp2.**` guna mencegah stripping R8 pada build release.
7. [`android/app/src/main/kotlin/com/example/qrypta/PassportImageChannelHandler.kt`](../../android/app/src/main/kotlin/com/example/qrypta/PassportImageChannelHandler.kt) *(Baru)* & [`android/app/src/main/kotlin/com/example/qrypta/MainActivity.kt`](../../android/app/src/main/kotlin/com/example/qrypta/MainActivity.kt)
   - Mengimplementasikan handler `MethodChannel` `'com.example.qrypta/passport_image'` untuk method `'decodeJpeg2000ToPng'` dengan eksekusi dekode `JP2Decoder(jp2Bytes).decode()` + kompresi lossless `Bitmap.CompressFormat.PNG` pada `Executors.newSingleThreadExecutor()`, me-`recycle()` bitmap, mengirim hasil pada `Handler(Looper.getMainLooper())`, serta membersihkan channel & executor pada `MainActivity.onDestroy()`.

### 3.4 Test Fixtures & Test Suite L1
8. [`test/fixtures/nfc_fixtures.dart`](../../test/fixtures/nfc_fixtures.dart)
   - Memperbarui `createSyntheticDg2Binary(...)` agar menanamkan JPEG `16x16` sintetis valid (dapat didekode penuh oleh `dart:ui`, dengan dukungan padding segmen `COM` `FF FE` untuk ukuran target seperti `15000` byte) serta varian `jpeg2000Jp2`, `jpeg2000Codestream`, `useTag7f2e`, `numFeaturePoints`, dan `customImageBytes`.
   - Menambahkan `validSyntheticJpegBytes`, `validSyntheticPngBytes`, `createSyntheticJp2Payload`, dan `createSyntheticJ2kPayload`.
9. [`test/phase8_nfc_passive_auth_test.dart`](../../test/phase8_nfc_passive_auth_test.dart)
   - Memperbarui test end-to-end Baca Chip Fase 1 agar turut memverifikasi `chipData.hasDisplayableFacePhoto`, `faceImageFormat == PassportFaceImageFormat.jpeg`, `faceWidth == 16`, `faceHeight == 16`, `faceDecodeError == null`.
   - Menambahkan **11 test baru** pada group `'Fase 2: DG2 Parser & Dual-Format Portrait Image Decoder (Level L1)'` (menguji parsing `5F2E`/`7F2E`, feature points, seleksi BHT, deteksi `JP2`/`J2K`, penolakan input korup, dekode JPEG & PNG nyata via `dart:ui`, penolakan JPEG korup tanpa placeholder, kontrak `MethodChannelJpeg2000Decoder`, `MissingPluginException`, kepatuhan R9 `PassportChipData.toJson()`, dan skenario JP2 end-to-end di `NfcPassportService.readPassport()`).

---

## 4. BUKTI VERIFIKASI EKSEKUSI

Seluruh perintah berikut dijalankan **setelah edit kode terakhir**:

1. **Analisis Statik File Target Fase 2:**
   ```bash
   flutter analyze lib/src/features/authentication/data/nfc/dg2_parser.dart lib/src/features/authentication/data/nfc/passport_image_decoder.dart lib/src/features/authentication/data/nfc/nfc_passport_service.dart lib/src/features/authentication/domain/models/nfc_passport_models.dart
   ```
   *Hasil:* `No issues found! (ran in 0.4s)` — **0 errors, 0 warnings, 0 infos**.

2. **Analisis Statik Seluruh `lib/`:**
   ```bash
   flutter analyze lib/
   ```
   *Hasil:* `86 issues found. (ran in 3.3s)` — jumlah issue identik dengan baseline sebelum Fase 2 (`86`), sehingga **0 issue baru** ditambahkan pada `lib/`.

3. **Reality Guard CI (`tools/reality_guard.sh`):**
   ```bash
   bash tools/reality_guard.sh
   ```
   *Hasil:* Exit code `0` — **13/13 PASS** (`🎉 [REALITY GUARD HIJAU] Seluruh kode mematuhi Golden Rules integritas.`).

4. **Test NFC Phase 8 & Fase 2 + Widget UI NFC:**
   ```bash
   flutter test test/phase8_nfc_passive_auth_test.dart test/phase8_nfc_widget_test.dart
   ```
   *Hasil:* `00:01 +49: All tests passed!` (**49/49 lulus**).

5. **Keseluruhan Test Suite Proyek:**
   ```bash
   flutter test
   ```
   *Hasil:* `00:07 +266: All tests passed!` (**266/266 lulus**, bertambah +11 test dari 255 pada Fase 1; 0 failed, 0 skipped).

6. **Kompilasi Android Kotlin (Debug & Release dengan `jp2-android:1.1.0`):**
   ```bash
   cd /home/ganen/qrypta/android && ./gradlew :app:compileDebugKotlin --no-daemon
   cd /home/ganen/qrypta/android && ./gradlew :app:compileReleaseKotlin --no-daemon
   ```
   *Hasil:* Kedua task keluar dengan exit code `0` — Debug: `BUILD SUCCESSFUL in 1m 4s`; Release: `BUILD SUCCESSFUL in 37s` (`133 actionable tasks: 2 executed, 131 up-to-date`).

---

## 5. CATATAN GAP JUJUR & LANGKAH BERIKUTNYA

1. **Gap Terbuka di Fase 2 (Wajib Dicatat Jujur):**
   - **Runtime JNI OpenJPEG (`.jp2` / `.j2k`):** Baru teruji sebatas kompilasi Kotlin terhadap `com.gemalto.jp2.JP2Decoder` dan kontrak Dart `MethodChannel`; dekode byte JPEG 2000 riil oleh library native `libopenjp2` di atas ART/Android (serta verifikasi penuh `assembleRelease` dengan R8 shrinker) belum diuji karena belum ada eksekusi pada emulator/perangkat Android.
   - **Hardware e-Paspor Fisik (L4):** Pembacaan `EF.DG2` asli dari buku e-Paspor RI belum dapat dijalankan di lingkungan headless ini.
2. **Langkah Lanjutan:**
   - Melanjutkan ke **Fase 3** ([`docs/RENCANA_KERJA_VERIFIKASI_CHIP_PASPOR_DG2.md`](../RENCANA_KERJA_VERIFIKASI_CHIP_PASPOR_DG2.md)): membangun `CscaTrustStore` drop-in (`assets/certs/csca/`, manifest + `.der`/`.pem`), verifikasi rantai sertifikat DSC -> CSCA & signature `EF.SOD` (RSA/ECDSA) secara kriptografis penuh, serta status jujur `UNVERIFIED_NO_TRUST_ANCHOR` [K-4].
