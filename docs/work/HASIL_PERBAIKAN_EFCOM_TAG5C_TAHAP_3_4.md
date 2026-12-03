# HASIL IMPLEMENTASI TAHAP 3 & TAHAP 4: PENYELARASAN METADATA PKI, FIXTURE ICAO `EF.COM` (`5C`), & PENGUJIAN L1

**Tanggal:** 2026-12-03  
**Dokumen Rencana Acuan:** [`docs/RENCANA_PERBAIKAN_EFCOM_TAG5C_NFC.md`](../RENCANA_PERBAIKAN_EFCOM_TAG5C_NFC.md)  
**Laporan Sebelumnya:** [`docs/work/HASIL_PERBAIKAN_EFCOM_TAG5C_TAHAP_1_2.md`](HASIL_PERBAIKAN_EFCOM_TAG5C_TAHAP_1_2.md)  
**Status:** Tahap 1 s/d Tahap 4 Selesai Diimplementasikan & Terverifikasi (L0/L1 Lulus)

---

## 1. Perubahan yang Diterapkan

### 1.1 Tahap 3 — Penyelarasan Model & Tampilan Metadata PKI
1. [`lib/src/features/authentication/domain/models/nfc_passport_models.dart`](../../lib/src/features/authentication/domain/models/nfc_passport_models.dart)
   - Menambahkan field `final bool efComParsed` (default `true` untuk kompatibilitas mundur) pada `PassportChipData` serta menyertakannya di `PassportChipData.toJson()`.
2. [`lib/src/features/authentication/data/nfc/nfc_passport_service.dart`](../../lib/src/features/authentication/data/nfc/nfc_passport_service.dart)
   - Mengisi `efComParsed: parsedEfCom != null` saat membangun `PassportChipData` di akhir `readPassport`.
3. [`lib/src/features/authentication/presentation/widgets/passport_flow/pki_security_modal.dart`](../../lib/src/features/authentication/presentation/widgets/passport_flow/pki_security_modal.dart)
   - Menambahkan `_ldsVersionLabel(PassportChipData? data)` pada `PkiSecurityModal`:
     - Jika `!data.efComParsed`: menampilkan **`N/A (EF.COM skipped)`** secara jujur.
     - Jika `data.ldsVersion` kosong: menampilkan `'N/A'`.
     - Selain itu menampilkan `data.ldsVersion` asli dari chip.

### 1.2 Tahap 4 — Perbaikan Test Fixture & Unit/Widget Test (L1)
1. [`test/fixtures/nfc_fixtures.dart`](../../test/fixtures/nfc_fixtures.dart)
   - Memperbarui `NfcTestFixtures.createEfComBinary` agar membentuk `EF.COM` sesuai standar **ICAO Doc 9303 Part 10**:
     - Tag `0x5F01`: `version` (default `'0107'`)
     - Tag `0x5F36`: `unicodeVersion` opsional (default `'040000'`)
     - Tag **`0x5C`**: `dataGroups` (default `[0x61, 0x75, 0x6E]`)
2. [`test/phase8_nfc_passive_auth_test.dart`](../../test/phase8_nfc_passive_auth_test.dart)
   - Memperbarui pengujian `parseEfCom` agar memverifikasi parsing `EF.COM` standar ICAO (`5F01` + `5F36` `'040000'` + `5C` `[0x61, 0x75, 0x6E]`) sekaligus memastikan penolakan (`ValidationFailure`) jika Tag `5C` absen atau bukan Tag `0x60`.
   - Menambahkan skenario bypass penuh di `readPassport`:
     - `EF.COM` valid tetapi tanpa entri DG2 (`[0x61, 0x6E]`) -> tetap membaca `DG2` dan `EF.SOD` (`efComParsed: true`, `dataGroupsPresent: [1, 14, 2]`).
     - `EF.COM` tidak memuat Tag `5C` (hanya `5F01` + `5F36`) -> dibypass (`efComParsed: false`, `ldsVersion: 'N/A'`, `dataGroupsPresent: [1, 2]`), `DG2` & Passive Auth tetap lulus.
     - `EF.COM` mengembalikan `SW 6A82` (*File Not Found*) -> dibypass, `DG2` & Passive Auth tetap lulus.
   - Menambahkan skenario negatif di `readPassport`:
     - Jika `DG2` benar-benar absen di chip (`SELECT 0102 -> 6A82`) -> tetap gagal dengan `NfcApduException`.
     - Jika terjadi `NfcTagLost` atau `SW 6982` (`NfcBacFailed`) saat membaca `EF.COM` -> error fatal tetap dilempar dan tidak dibypass.
   - Memperbaiki `_buildBacCardTransceiver` (`wrapSm`) agar respons APDU terproteksi SM dengan `DO'99` (`6A82`) memakai outer status `9000` sesuai ICAO Doc 9303 Part 11 sehingga SSC tidak keluar sinkronisasi.
3. [`test/phase8_nfc_widget_test.dart`](../../test/phase8_nfc_widget_test.dart)
   - Menambahkan widget test `L1: PkiSecurityModal displays honest N/A (EF.COM skipped) and read DGs when efComParsed is false` yang memverifikasi tampilan `'N/A (EF.COM skipped)'` dan `'DG1, DG2'`.

---

## 2. Hasil Verifikasi Setelah Perubahan Terakhir

Perintah verifikasi yang dijalankan:

```bash
flutter analyze lib/src/features/authentication/data/nfc/nfc_passport_service.dart lib/src/features/authentication/domain/models/nfc_passport_models.dart lib/src/features/authentication/presentation/widgets/passport_flow/pki_security_modal.dart
flutter test test/phase8_nfc_passive_auth_test.dart test/phase8_nfc_widget_test.dart
```

- **Static Analysis (3 file `lib/` yang diubah):** `No issues found! (ran in 0.9s)`
- **Unit & Widget Tests (`phase8_nfc_passive_auth_test.dart` & `phase8_nfc_widget_test.dart`):** **75/75 test LULUS (`All tests passed!`)**.
- **Catatan L4 (Perangkat Fisik):** Pengujian fisik ulang terhadap chip e-Paspor di perangkat Android NFC tetap perlu dilakukan langsung di HP untuk konfirmasi *end-to-end* perangkat keras.
