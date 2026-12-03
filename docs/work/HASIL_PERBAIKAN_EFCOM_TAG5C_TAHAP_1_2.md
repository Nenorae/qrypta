# HASIL IMPLEMENTASI TAHAP 1 & TAHAP 2: PERBAIKAN PARSER `EF.COM` (`5C`) & BYPASS OPSIONAL DI `NfcPassportService`

**Tanggal:** 2026-12-03  
**Dokumen Rencana Acuan:** [`docs/RENCANA_PERBAIKAN_EFCOM_TAG5C_NFC.md`](../RENCANA_PERBAIKAN_EFCOM_TAG5C_NFC.md)  
**Status:** Tahap 1 & Tahap 2 Selesai Diimplementasikan (Tahap 3 & Tahap 4 Belum Dikerjakan)

---

## 1. Perubahan yang Diterapkan

Seluruh perubahan pada Tahap 1 dan Tahap 2 diterapkan di:
- [`lib/src/features/authentication/data/nfc/nfc_passport_service.dart`](../../lib/src/features/authentication/data/nfc/nfc_passport_service.dart)

### 1.1 Tahap 1 — Perbaikan Parser `NfcPassportService.parseEfCom`
**Lokasi:** [`nfc_passport_service.dart#L439-L501`](../../lib/src/features/authentication/data/nfc/nfc_passport_service.dart#L439-L501)

1. **Membaca *Tag List* dari Tag `0x5C`:**
   - Mengubah kondisi pembacaan daftar Data Group dari `tlv.tag == 0x5F36` menjadi **`tlv.tag == 0x5C`**.
   - Setiap byte di dalam Tag `0x5C` tetap dipetakan menggunakan `_efComTagToDgNumber(rawTagByte)` (mendukung tag ICAO `0x61..0x70`).
2. **Menangani Tag `0x5F36` sesuai fungsi aslinya (*Unicode Version Number*):**
   - `tlv.tag == 0x5F36` tidak lagi dianggap sebagai daftar Data Group; isinya divalidasi sebagai string UTF-8/ASCII (melempar `ValidationFailure` bila encoding rusak).
   - Validasi encoding UTF-8 pada Tag `0x5F01` (*LDS Version*) juga dibungkus `try/on FormatException` agar melempar `ValidationFailure` bertipe.
3. **Pesan error diperbaiki:**
   - Saat daftar tag kosong, pesan error menjadi:  
     `ValidationFailure('EF.COM chip paspor tidak memuat daftar Data Group (Tag 5C)')`.

### 1.2 Tahap 2 — Menjadikan `EF.COM` Opsional (*Non-Blocking*) di `readPassport`
**Lokasi:** [`nfc_passport_service.dart#L84-L163`](../../lib/src/features/authentication/data/nfc/nfc_passport_service.dart#L84-L163) & [`nfc_passport_service.dart#L392-L437`](../../lib/src/features/authentication/data/nfc/nfc_passport_service.dart#L392-L437)

1. **Menambahkan helper `_tryReadOptionalEfCom` & `_isFatalSecureMessagingError`:**
   - Error fatal koneksi dan autentikasi tetap dilempar ulang (`rethrow`), yaitu:
     - `NfcTagLost`
     - `RequestTimeout`
     - `NfcBacFailed`
     - `NfcApduException` terkait kegagalan keamanan/SM (`SW 6982`, `6987`, `6988`, pesan `'Verifikasi MAC'`, atau `'Padding Method 2'`).
   - Error format atau ketiadaan `EF.COM` (`ValidationFailure`, `FormatException`, serta `NfcApduException` non-SM pada pembacaan file `011E` seperti `SW 6A82`) ditangani dengan mengembalikan `null` dan mengirim pembaruan progres ke `onProgress`, lalu proses tetap berlanjut ke `DG1`.
2. **Menghapus pemblokir keras `DG2` berbasis `EF.COM`:**
   - Validasi `if (!parsedEfCom.tagsPresent.contains(2))` dihapus sebelum pembacaan `DG2` (`0102`), sehingga setelah `DG1` tervalidasi konsisten dengan MRZ kamera, `readPassport` langsung membaca `DG2` dan `EF.SOD`.
3. **Pengisian `PassportChipData`:**
   - `ldsVersion`: `parsedEfCom?.ldsVersion ?? 'N/A'`
   - `dataGroupsPresent`: `{...parsedEfCom.tagsPresent, 1, 2}.toList()` bila `EF.COM` berhasil di-parse, atau `[1, 2]` bila `EF.COM` dilewati.

---

## 2. Hasil Verifikasi (`flutter analyze` & `flutter test`)

Perintah yang dijalankan setelah perubahan terakhir:

```bash
flutter analyze lib/src/features/authentication/data/nfc/nfc_passport_service.dart
flutter test test/phase8_nfc_passive_auth_test.dart test/phase8_nfc_widget_test.dart
```

### 2.1 Hasil `flutter analyze`
- **Status:** **LULUS** (`No issues found! (ran in 0.5s)`).

### 2.2 Hasil `flutter test`
- **Ringkasan:** **71 test lulus, 2 test gagal** (exit code `1`).
- **2 test yang gagal** berasal dari fixture uji lama di [`test/fixtures/nfc_fixtures.dart#L52-L62`](../../test/fixtures/nfc_fixtures.dart#L52-L62) (`NfcTestFixtures.createEfComBinary`) yang belum diperbarui karena masuk cakupan **Tahap 4**:
  1. `L1: parseEfCom supports ICAO tag bytes (61/75/6E), fixture indices, and rejects invalid EF.COM without fallback`  
     - Gagal pada `test/phase8_nfc_passive_auth_test.dart:749` dengan `ValidationFailure: EF.COM chip paspor tidak memuat daftar Data Group (Tag 5C)` karena `createEfComBinary` masih membuat tag `0x5F36` bukan `0x5C`.
  2. `L1 End-to-End: NfcPassportService reads EF.COM, DG1, 15KB DG2, and EF.SOD over real BAC Secure Messaging`  
     - Proses pembacaan chip **berhasil melewati `EF.COM` dan menyelesaikan pembacaan `DG1`, `DG2` (15KB), serta `EF.SOD`** (membuktikan mekanisme bypass Tahap 2 bekerja), lalu gagal di assertion `test/phase8_nfc_passive_auth_test.dart:1008` karena `Expected: [1, 2, 14]`, `Actual: [1, 2]` akibat `EF.COM` dari fixture tidak memiliki Tag `5C`.
- **Catatan tambahan untuk Tahap 4:**
  - Test `L1 Negative: NfcPassportService rejects EF.COM missing DG2 entry` (`test/phase8_nfc_passive_auth_test.dart:773`) saat ini masih lulus secara kebetulan karena mock transceiver-nya tidak menangani `SELECT 0102` (tetap memakai buffer `dg1` sehingga `Dg2Parser.parse` melempar `ValidationFailure`). Test ini tetap perlu diperbarui di Tahap 4 agar menguji perilaku bypass `EF.COM` yang akurat (`SELECT 0102 -> 6A82` saat DG2 memang absen vs sukses saat DG2 ada).

---

## 3. Langkah Berikutnya (Belum Dikerjakan)

- **Tahap 3:** Evaluasi akhir tampilan `ldsVersion` & `dataGroupsPresent` pada model/UI (`PkiSecurityModal`).
- **Tahap 4:** Memperbaiki `NfcTestFixtures.createEfComBinary` agar menggunakan Tag `0x5C` (+ opsional `0x5F36` Unicode version) dan memperbarui/menambah kasus uji di `test/phase8_nfc_passive_auth_test.dart`, lalu menjalankan ulang seluruh suite test & verifikasi fisik paspor (L4).
