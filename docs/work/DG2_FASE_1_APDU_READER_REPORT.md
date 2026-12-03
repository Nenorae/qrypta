# LAPORAN REKAP KERJA: FASE 1 (HARDENING PROTOKOL APDU, READER `EF.DG2`, & PARSER `EF.COM`/`DG1`)

**Proyek:** Qrypta & Bali Tourist ID  
**Master Plan:** [`docs/RENCANA_KERJA_VERIFIKASI_CHIP_PASPOR_DG2.md`](../RENCANA_KERJA_VERIFIKASI_CHIP_PASPOR_DG2.md) (Fase 1)  
**Branch Kerja:** `fix/real-behavior`  
**Tanggal Eksekusi:** 3 Desember 2026  
**Status Fase (Lapisan Protokol & Perangkat Lunak L0/L1):** ✅ **LULUS 100% (Tanpa Fake Pass)**  
**Status Pengujian Perangkat Fisik (L4 Hardware):** ⚠️ **BELUM DIUJI / TERTUNDA** *(Lingkungan server Linux headless tanpa controller NFC dan tanpa buku e-Paspor RI fisik)*

---

## 1. RINGKASAN EKSEKUTIF

Fase 1 merupakan fondasi protokol dan pembacaan biner sebelum dekoding gambar (`DG2`, Fase 2), penguatan signature Passive Authentication & `CscaTrustStore` drop-in (Fase 3), dan penyimpanan/tampilan foto profil terenkripsi (Fase 4).

Sebelum Fase 1:
- `NfcPassportService.readPassport()` hanya membaca `EF.COM`, `DG1`, dan `EF.SOD`; konstanta `ApduService.fileIdDg2` (`01 02`) sudah tersedia tetapi **tidak pernah dibaca**.
- `ApduService.readFullElementaryFile()` hanya membaca 4 byte header awal dan `_extractAsn1Length()` hanya mendukung panjang hingga `0x82` dengan fallback semu (`256`/`512`/`1024`).
- `ApduService.readBinary()` memakai `chunkSize = 128` statis, tidak menjaga batas bit-8 `P1` untuk `offset > 32767` (odd-INS `0xB1`), tidak menoleransi `SW 6282` (EOF warning), tidak memulihkan `SW 6Cxx` (wrong `Le`), dan tidak menurunkan ukuran chunk saat `SW 6700` atau `RequestTimeout`.
- `NfcPassportService._parseEfCom()` memiliki silent fallback ke `(ldsVersion: '1.7', tagsPresent: [1, 2, 14])` bila byte awal bukan `0x60`.
- `NfcPassportService._parseDg1Mrz()` mencari karakter `'P'`/`'I'`/`'A'` langsung dari string `utf8.decode(dg1Bytes)` tanpa mem-parsing BER-TLV `0x61 -> 0x5F1F` terlebih dahulu.
- `NfcReadStage` tidak memiliki tahap `readingDg2` dan `PassportChipData` belum menyimpan `rawDg2`.

Melalui eksekusi Fase 1, seluruh celah di atas telah diperbaiki pada lapisan protokol, model, layanan, dan diuji melalui unit test L1 ber-BAC + Secure Messaging penuh.

---

## 2. MATRIKS EVALUASI KPI FASE 1 (TANPA FAKE PASS)

| # | KPI Fase 1 (`RENCANA_KERJA_VERIFIKASI_CHIP_PASPOR_DG2.md`) | Level | Hasil Aktual | Bukti & Catatan Jujur |
| :- | :--- | :--- | :--- | :--- |
| **1** | Parsing header ASN.1 BER-TLV (`0x81`, `0x82`, `0x83`, multi-byte tag) via probe awal 8 byte tanpa fallback angka acak | L1 | ✅ **LULUS** | `ApduService.extractAsn1HeaderInfo` teruji untuk tag 1-byte, `0x7F61`, length `<0x80`, `0x81`, `0x82`, `0x83` (>64 KB), dan menolak `0x80` indefinite dengan `NfcApduException`. |
| **2** | Adaptive chunking (`getMaxChunkSize()`), backoff `SW 6700`/`RequestTimeout`, pemulihan `SW 6Cxx`, dan handling `SW 6282` EOF warning | L1 | ✅ **LULUS** | Teruji pada `MemoryIsoDepTransceiver` dengan payload `EF.DG2` sintetis `> 12 KB` (`chunkSize` turun dari `224 -> 128`, pulih dari `6C 40`, dan selesai bersih pada `62 82` akhir file). |
| **3** | Dukungan pembacaan `offset > 32767` (`odd-INS 0xB1` + `DO'54`) & penjagaan bit-8 `P1` pada `INS 0xB0` | L1 | ✅ **LULUS** | `ApduService.readBinary` pada offset `0x8010` mengirim `00 B1 00 00 04 54 02 80 10 04`. |
| **4** | Pembacaan `EF.DG2` (`01 02`) dengan callback progres KB real-time & pencatatan `rawDg2` di `PassportChipData` | L1 | ✅ **LULUS** | `NfcPassportService.readPassport` mengeksekusi `NfcReadStage.readingDg2`, mengirim progres `"Reading passport portrait photo (DG2): X / Y KB..."`, mengisi `rawDg2` & `dg2ByteLength`, dan memvalidasi `{1: dg1, 2: dg2}` di PA. |
| **5** | Eliminasi silent fallback di `parseEfCom` & perbaikan parser BER-TLV `parseDg1Mrz` (`0x61 -> 0x5F1F`) | L1 | ✅ **LULUS** | `parseEfCom` mendukung byte tag ICAO (`0x61`, `0x75`, `0x6E`) & fixture (`0x01`, `0x02`, `0x0E`), menolak `EF.COM` tanpa `0x60` atau tanpa `DG2`; `parseDg1Mrz` menolak `DG1` tanpa `0x61`/`0x5F1F`. |
| **6** | Reality Guard CI (`tools/reality_guard.sh`) & Analisis Statik Dart pada modul NFC | L0 | ✅ **LULUS** | `reality_guard.sh` **13/13 HIJAU**; `flutter analyze` pada modul NFC menghasilkan **0 errors, 0 warnings** (hanya 4 info pre-existing `depend_on_referenced_packages` untuk `pointycastle`). |
| **7** | Regresi seluruh test suite proyek (`flutter test`) | L1 | ✅ **LULUS (255/255)** | Bertambah dari 248 (baseline dengan diff lokal) menjadi **255 tests passing** (7 test baru Fase 1). |
| **8** | Query `IsoDepAndroid.getMaxTransceiveLength()` & baca `EF.DG2` pada **e-Paspor Indonesia fisik** | L4 | ⚠️ **BELUM DIUJI / TERTUNDA** | **Penyebab:** Lingkungan eksekusi adalah server Linux headless tanpa modul hardware NFC dan tanpa buku e-Paspor RI fisik; tampilan foto di UI baru diimplementasikan pada Fase 2 & Fase 4. |

---

## 3. RINCIAN PERUBAHAN TEKNIS PER FILE

### 3.1 `lib/src/features/authentication/data/nfc/iso_dep_transceiver.dart`
- Menambahkan kontrak `Future<int> getMaxChunkSize() async => 128;` pada `IsoDepTransceiver`.
- Mengimplementasikan `NfcManagerIsoDepTransceiver.getMaxChunkSize()` yang membaca `_isoDepAndroid.getMaxTransceiveLength()`, menyisihkan margin 36 byte untuk overhead APDU & Secure Messaging (`DO'87`/`DO'99`/`DO'8E` + `SW1-SW2`), serta membatasi hasil pada rentang aman `32..224` byte.
- Menambahkan parameter konstruktor `maxChunkSize` (default `128`) dan getter `timeoutMs` pada `MemoryIsoDepTransceiver` untuk pengujian deterministik ukuran chunk besar/kecil di level L1.
- Membersihkan import `dart:typed_data` yang tidak diperlukan (`package:flutter/services.dart` sudah menyediakannya).

### 3.2 `lib/src/features/authentication/data/nfc/apdu_service.dart`
- **Probing & Parsing Panjang ASN.1 (`extractAsn1HeaderInfo` & `parseBerTlv`):**
  - Mengganti `_extractAsn1Length` (yang hanya membaca 4 byte dan memakai angka fallback statis) dengan `extractAsn1HeaderInfo(Uint8List header)` yang mem-parsing tag 1-byte maupun multi-byte (`(b & 0x1F) == 0x1F`) serta panjang BER-TLV pendek (`< 0x80`) maupun panjang (`0x81`, `0x82`, `0x83` hingga > 64 KB).
  - Menolak panjang indefinite (`0x80`) dan header terpotong dengan melempar `NfcApduException`.
  - Menambahkan `parseBerTlv(Uint8List data, int offset)` untuk mendukung tag multi-byte (`0x5F01`, `0x5F36`, `0x5F1F`, `0x7F61`, `0x7F60`, `0x5F2E`, `0x7F2E`).
- **`readFullElementaryFile`:**
  - Melakukan probe awal `8` byte (`probeLength = 8`), menangani file kecil (`totalLength <= 8`) secara bersih, dan menerima parameter `onProgress(int bytesRead, int totalBytes)`.
  - Membaca chunk awal sesuai `await transceiver.getMaxChunkSize()` (clamp `32..224`), menurunkan ukuran chunk secara bertahap (`224 -> 128 -> 112 -> 64 -> 32`) jika chip mengembalikan `SW 6700` atau `RequestTimeout`.
- **Penanganan `READ BINARY`, `62 82`, `6C XX`, dan `offset > 32767`:**
  - Menjaga bit-8 `P1` tetap `0` (`(offset >> 8) & 0x7F`) untuk `INS 0xB0` (`offset <= 0x7FFF`).
  - Untuk `offset > 0x7FFF`, membentuk perintah odd-INS `0xB1` (`00 B1 00 00 Lc [54 len offsetBytes] Le`) sesuai ISO/IEC 7816-4.
  - Memulihkan `SW 6C XX` (wrong `Le`) dengan mengulang `READ BINARY` pada offset yang sama menggunakan `exactLe` yang dilaporkan kartu.
  - Memperbarui `_unwrapSecureMessaging` (dengan flag `allowEofWarning`) dan `_readBinarySingle` agar status `SW 0x62 0x82` (baik pada outer SW maupun `DO'99`) tetap mendekripsi data yang tersedia dan mengembalikan flag `isEof`, serta menolak jika `62 82` terjadi secara prematur sebelum `totalLength` tercapai.
  - Menambahkan penjagaan `response.length < 2` sebelum membaca status word di `_readBinarySingle`.

### 3.3 `lib/src/features/authentication/domain/models/nfc_passport_models.dart`
- Menambahkan nilai enum `NfcReadStage.readingDg2` dengan deskripsi `'Reading passport portrait photo (DG2)...'` dan progres `0.72` (menyelaraskan bobot `checkingHardware=0.05`, `waitingForPassport=0.15`, `establishingSecureChannel=0.30`, `readingEfCom=0.40`, `readingDg1=0.50`, `readingDg2=0.72`, `readingEfSod=0.92`, `completed=1.0`).
- Menambahkan field `final Uint8List? rawDg2;` dan getter `int get dg2ByteLength => rawDg2?.length ?? 0;` pada `PassportChipData`, serta mencatat `dg2ByteLength` di `toJson()` tanpa menyertakan byte mentah foto (mematuhi Golden Rule R9).

### 3.4 `lib/src/features/authentication/data/nfc/nfc_passport_service.dart`
- Mengubah `readPassport()` agar:
  1. Mem-parsing `EF.COM` secara ketat via `parseEfCom` dan memvalidasi keberadaan `DG2` (`tagsPresent.contains(2)`).
  2. Mem-parsing `DG1` secara ketat via `parseDg1Mrz` (`Tag 0x61 -> Tag 0x5F1F -> 88 byte TD3` dengan `MrzParser.parse(..., strict: true)`).
  3. Membaca `EF.DG2` (`ApduService.fileIdDg2`) dengan callback progres KB (`Reading passport portrait photo (DG2): X / Y KB...`).
  4. Mengirim `{1: dg1Bytes, 2: dg2Bytes}` ke `_passiveAuthService.verifyPassiveAuthentication(...)` dan menyertakan `rawDg2` pada `PassportChipData`.
- Menghapus fallback diam-diam `[1, 2, 14]` di `parseEfCom`, mendukung pemetaan byte tag ICAO (`0x61->1`, `0x75->2`, `0x6E->14`, dst.) maupun angka indeks (`1..16`), dan melempar `ValidationFailure` bila struktur `EF.COM` tidak valid.
- Membersihkan unused field `_trustStore` dan unused catch variable `e` pada handler `NfcApduException`/`NfcBacFailed`.

### 3.5 Fixtures & Test Suite
- [`test/fixtures/nfc_fixtures.dart`](../../test/fixtures/nfc_fixtures.dart):
  - Menambahkan `NfcTestFixtures.createSyntheticDg2Binary({int imagePayloadSize = 1024})` berisi struktur TLV `0x75 -> 0x7F61 -> 0x7F60 -> 0x5F2E` + header BDB `FAC\0` + byte JPEG sintetis non-PII (mematuhi R9).
  - Memperbarui `NfcTestFixtures.createSodBinary(...)` dengan parameter opsional `Uint8List? dg2Bytes` untuk menyertakan hash `DG2` pada `LDSSecurityObject`.
- [`test/phase8_nfc_passive_auth_test.dart`](../../test/phase8_nfc_passive_auth_test.dart):
  - Menambahkan 7 test baru pada group `'Fase 1 (DG2): APDU Hardening, BER-TLV Parsers & End-to-End DG2 Chip Read (Level L1)'` (total test di file ini naik dari 26 menjadi **33**, ditambah 5 test di `phase8_nfc_widget_test.dart` = **38 test NFC/widget**).

---

## 4. BUKTI VERIFIKASI EKSEKUSI

Seluruh perintah verifikasi dijalankan **setelah edit kode terakhir**:

1. **Analisis Statik Modul NFC:**
   ```bash
   flutter analyze lib/src/features/authentication/data/nfc/ lib/src/features/authentication/domain/models/nfc_passport_models.dart
   ```
   *Hasil:* `4 issues found` — **0 errors, 0 warnings** (hanya 4 `info` pre-existing `depend_on_referenced_packages` untuk `pointycastle` pada `bac_crypto.dart` dan `sod_parser.dart`).

2. **Analisis Statik Seluruh `lib/`:**
   ```bash
   flutter analyze lib/
   ```
   *Hasil:* `86 issues found` — **0 errors** (seluruh warning/info berada di file pra-existing di luar cakupan Fase 1).

3. **Reality Guard CI (`tools/reality_guard.sh`):**
   ```bash
   bash tools/reality_guard.sh
   ```
   *Hasil:* **13/13 PASS** (`🎉 [REALITY GUARD HIJAU] Seluruh kode mematuhi Golden Rules integritas.`).

4. **Test NFC & Widget (`phase8_nfc_passive_auth_test.dart` + `phase8_nfc_widget_test.dart`):**
   ```bash
   flutter test test/phase8_nfc_passive_auth_test.dart test/phase8_nfc_widget_test.dart
   ```
   *Hasil:* `00:02 +38: All tests passed!` (**38/38 lulus**).

5. **Keseluruhan Test Suite Proyek:**
   ```bash
   flutter test
   ```
   *Hasil:* `00:07 +255: All tests passed!` (**255/255 lulus**, 0 failed, 0 skipped).

---

## 5. HAL YANG BELUM DAPAT DIUJI & LANGKAH BERIKUTNYA

1. **Belum Diuji di Fase 1 (Jujur / Non-Fake Pass):**
   - **L4 Hardware Test (`IsoDepAndroid.getMaxTransceiveLength()` & e-Paspor Indonesia fisik):** Belum diuji karena mesin eksekusi tidak memiliki hardware NFC maupun paspor fisik, serta dekoder gambar JPEG/JP2 dan tampilan UI foto chip baru akan dibangun pada **Fase 2** dan **Fase 4**.
   - **Verifikasi Kriptografis Signature `EF.SOD` & CSCA Drop-in:** Belum dikerjakan pada Fase 1 (merupakan cakupan **Fase 3**).
2. **Langkah Lanjutan:**
   - Melanjutkan ke **Fase 2** (`Dg2Parser` + `PassportImageDecoder` untuk JPEG dan JPEG 2000 via OpenJPEG native Android).
