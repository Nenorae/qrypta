# RENCANA PERUBAHAN: PERBAIKAN PARSER `EF.COM` (TAG `5C` VS `5F36`) & BYPASS OPSIONAL UNTUK PEMBACAAN `DG2`

**Proyek:** Qrypta  
**Tanggal:** 2026-12-03  
**Konteks:** Kegagalan membaca chip e-Paspor fisik dengan pesan error:  
`EF.COM chip paspor tidak memuat daftar Data Group (Tag 5F36)`

---

## 1. Ringkasan Akar Masalah (Hasil Verifikasi Kode)

Berdasarkan pemeriksaan langsung pada kode sumber di `lib/` dan `test/`, ditemukan tiga hal:

1. **Salah target tag pada parser `EF.COM`:**
   - Di [`NfcPassportService.parseEfCom`](../lib/src/features/authentication/data/nfc/nfc_passport_service.dart#L395-L436), parser membaca daftar Data Group dari **`tlv.tag == 0x5F36`** dan sama sekali **tidak menangani `tlv.tag == 0x5C`**.
   - Sesuai standar **ICAO Doc 9303 Part 10**, pada `EF.COM` (Tag `60`):
     - `5F01` = *LDS Version Number* (mis. `"0107"`).
     - `5F36` = *Unicode Version Number* (mis. `"040000"`, byte ASCII `0x30 0x34 0x30 0x30 0x30 0x30`).
     - **`5C`** = *Tag List* / daftar Data Group yang tersedia (mis. `0x61` = DG1, `0x75` = DG2).
   - Pada paspor asli, Tag `5C` terlewati dan byte ASCII pada `5F36` gagal dipetakan di [`_efComTagToDgNumber`](../lib/src/features/authentication/data/nfc/nfc_passport_service.dart#L438-L491), sehingga `tags` kosong dan melempar `ValidationFailure`.

2. **Ketergantungan wajib (*hard dependency*) pada `EF.COM` di alur `readPassport`:**
   - Di [`NfcPassportService.readPassport`](../lib/src/features/authentication/data/nfc/nfc_passport_service.dart#L84-L110):
     - Pembacaan & parsing `EF.COM` (`011E`) tidak memiliki mekanisme toleransi sehingga kegagalan pada `EF.COM` langsung membatalkan seluruh proses sebelum membaca `DG1` (`0101`) dan `DG2` (`0102`).
     - Terdapat guard keras `if (!parsedEfCom.tagsPresent.contains(2))` ([baris 106–110](../lib/src/features/authentication/data/nfc/nfc_passport_service.dart#L106-L110)) yang langsung menggagalkan pembacaan `DG2`, padahal `EF.COM` bersifat *unsigned/informational* dan kebenaran data chip tetap diverifikasi secara kriptografis melalui `EF.SOD` pada Passive Authentication.

3. **Fixture & unit test ikut menggunakan tag yang keliru:**
   - [`NfcTestFixtures.createEfComBinary`](../test/fixtures/nfc_fixtures.dart#L52-L62) menulis daftar DG ke Tag `0x5F 0x36` alih-alih `0x5C`, sehingga bug di atas tidak tertangkap oleh [`test/phase8_nfc_passive_auth_test.dart`](../test/phase8_nfc_passive_auth_test.dart#L743-L758).

4. **Verifikasi komponen lain (tidak bermasalah pada kasus ini):**
   - [`ApduService.parseBerTlv`](../lib/src/features/authentication/data/nfc/apdu_service.dart#L680-L721) dan [`ApduService.extractAsn1HeaderInfo`](../lib/src/features/authentication/data/nfc/apdu_service.dart#L629-L677) sudah menghitung offset tag 1-byte (`0x60`, `0x5C`) dan multi-byte (`0x5F01`, `0x5F36`) dengan benar.
   - Munculnya error spesifik pada pengecekan `tags.isEmpty` (setelah `0x60` dan `0x5F01` berhasil lolos) membuktikan autentikasi BAC/PACE, `READ BINARY`, dan dekripsi/MAC Secure Messaging sudah berjalan normal.

---

## 2. Daftar Perubahan yang Direncanakan

### Tahap 1 — Perbaikan Parser `EF.COM` Sesuai ICAO Doc 9303
**Target file:** [`lib/src/features/authentication/data/nfc/nfc_passport_service.dart`](../lib/src/features/authentication/data/nfc/nfc_passport_service.dart)

1. Pada `NfcPassportService.parseEfCom`:
   - Ubah pembacaan daftar Data Group dari `tlv.tag == 0x5F36` menjadi **`tlv.tag == 0x5C`**.
   - Tangani `tlv.tag == 0x5F36` sebagai **Unicode Version Number** (opsional, didekode UTF-8 bila ada; tidak lagi dipaksa sebagai daftar Data Group).
   - Perbarui pesan `ValidationFailure` ketika `tags.isEmpty` dari:
     `'EF.COM chip paspor tidak memuat daftar Data Group (Tag 5F36)'`  
     menjadi:  
     `'EF.COM chip paspor tidak memuat daftar Data Group (Tag 5C)'`.
   - Pertahankan sifat ketat `parseEfCom` (tetap melempar `ValidationFailure` bila Tag `0x60`, `0x5F01`, atau `0x5C` tidak valid/kosong saat method ini dipanggil langsung, tanpa *silent fallback* palsu).

---

### Tahap 2 — Menjadikan Pembacaan `EF.COM` Opsional (*Non-Blocking*) di `readPassport`
**Target file:** [`lib/src/features/authentication/data/nfc/nfc_passport_service.dart`](../lib/src/features/authentication/data/nfc/nfc_passport_service.dart)

1. Pada [`NfcPassportService.readPassport`](../lib/src/features/authentication/data/nfc/nfc_passport_service.dart#L84-L110):
   - Bungkus pembacaan & parsing `EF.COM` dalam blok `try/catch` yang selektif:
     - **Error fatal koneksi/autentikasi tetap harus dilempar ulang (`rethrow`):** `NfcTagLost`, `RequestTimeout`, `NfcBacFailed`, serta error integritas/penolakan SM (`SW 6982`, `6987`, `6988`, atau verifikasi MAC gagal) tidak boleh ditelan.
     - **Error format/ketiadaan `EF.COM` (`ValidationFailure`, `FormatException`, atau `NfcApduException` non-SM seperti `SW 6A82` *File Not Found*):** jangan hentikan `readPassport`; lanjutkan ke tahap `DG1` (`0101`), `DG2` (`0102`), dan `EF.SOD` (`011D`).
   - Hilangkan blokir keras `if (!parsedEfCom.tagsPresent.contains(2))` sebelum membaca `DG2`.
     - Tetap lanjutkan `ApduService.readFullElementaryFile(..., ApduService.fileIdDg2, ...)` selama autentikasi BAC/PACE & pencocokan `DG1` MRZ berhasil.
     - Jika chip paspor memang tidak memiliki file `DG2`, perintah `SELECT FILE 0102` akan ditolak kartu (`SW 6A82`) sehingga kegagalan tetap dilaporkan secara jujur.
   - Pengisian metadata pada `PassportChipData`:
     - Jika `EF.COM` berhasil di-parse: gunakan `ldsVersion` dan `tagsPresent` asli dari `EF.COM` (dan pastikan DG yang memang berhasil dibaca tercermin secara akurat jika `EF.COM` tidak lengkap).
     - Jika `EF.COM` dilewati karena gagal baca/parse: isi `ldsVersion` secara jujur (misalnya `'N/A'` — selaras dengan fallback tampilan di [`pki_security_modal.dart`](../lib/src/features/authentication/presentation/widgets/passport_flow/pki_security_modal.dart#L79)) dan isi `dataGroupsPresent` berdasarkan Data Group yang benar-benar berhasil dibaca dari chip (`[1, 2]`).

---

### Tahap 3 — Penyelarasan Tampilan Metadata PKI (Bila Diperlukan)
**Target file:**
- [`lib/src/features/authentication/domain/models/nfc_passport_models.dart`](../lib/src/features/authentication/domain/models/nfc_passport_models.dart)
- [`lib/src/features/authentication/presentation/widgets/passport_flow/pki_security_modal.dart`](../lib/src/features/authentication/presentation/widgets/passport_flow/pki_security_modal.dart)

1. Pastikan `PassportChipData` dan `PkiSecurityModal` menampilkan `ldsVersion` secara jujur ketika `EF.COM` dilewati (tidak menampilkan versi palsu seperti `'0107'` jika tidak berasal dari chip).
2. Pastikan `dataGroupsPresent` yang ditampilkan di `PkiSecurityModal` tidak menampilkan `'N/A'` apabila `DG1` dan `DG2` nyata berhasil dibaca meski `EF.COM` bermasalah.

---

### Tahap 4 — Perbaikan Test Fixture & Penambahan Skenario Uji (L1)
**Target file:**
- [`test/fixtures/nfc_fixtures.dart`](../test/fixtures/nfc_fixtures.dart)
- [`test/phase8_nfc_passive_auth_test.dart`](../test/phase8_nfc_passive_auth_test.dart)

1. **Perbaiki [`NfcTestFixtures.createEfComBinary`](../test/fixtures/nfc_fixtures.dart#L52-L62):**
   - Gunakan struktur `EF.COM` sesuai standar ICAO Doc 9303:
     - Tag `0x5F01`: `version` (default `'0107'`)
     - Tag `0x5F36`: `unicodeVersion` opsional (default `'040000'`)
     - Tag **`0x5C`**: `dataGroups` (default `[0x61, 0x75, 0x6E]` atau sesuai argumen pemanggil)
   - Pastikan urutan/panjang payload dihitung benar di dalam Tag `0x60`.

2. **Perbarui & tambah unit test di [`test/phase8_nfc_passive_auth_test.dart`](../test/phase8_nfc_passive_auth_test.dart):**
   - **Update test `parseEfCom`:**
     - Uji parsing `EF.COM` ICAO lengkap yang berisi `5F01` (`'0108'`), `5F36` (`'040000'`), dan `5C` (`[0x61, 0x75, 0x6E]`) -> menghasilkan `ldsVersion == '0108'` dan `tagsPresent == [1, 2, 14]`.
     - Uji penolakan (`ValidationFailure`) ketika `EF.COM` hanya memuat `5F01` + `5F36` tanpa Tag `5C`.
   - **Update test negatif EF.COM tanpa entri DG2 (sekitar baris 773):**
     - Karena `EF.COM` tidak lagi memblokir pembacaan `DG2`, sesuaikan skenario uji agar memverifikasi:
       1. Jika `EF.COM` tidak mencantumkan DG2 (`5C` hanya `[0x61, 0x6E]`) **atau** `EF.COM` rusak/corrupt, `readPassport` **tetap mencoba membaca `DG2`** dan berhasil mengekstrak foto + Passive Authentication bila `DG2` ada di chip.
       2. Jika `EF.COM` tidak mencantumkan DG2 **dan** chip juga menolak `SELECT FILE 0102` (`SW 6A82`), `readPassport` tetap gagal dengan `NfcApduException` (bukan lolos palsu).
       3. Jika koneksi terputus (`NfcTagLost`) atau autentikasi ditolak (`6982`) saat membaca `EF.COM`, `readPassport` tetap gagal segera dan tidak membypass error fatal.

---

## 3. Rencana Verifikasi

1. **Static analysis & unit test (L0 / L1):**
   - `flutter analyze`
   - `flutter test test/phase8_nfc_passive_auth_test.dart test/phase8_nfc_widget_test.dart`
2. **Pengujian perangkat fisik (L4):**
   - Uji pindai ulang chip e-Paspor fisik yang sebelumnya gagal pada layar NFC:
     - Pastikan proses melewati tahap `EF.COM` tanpa error `Tag 5F36`.
     - Pastikan `DG1` (MRZ), `DG2` (foto wajah), dan `EF.SOD` (Passive Authentication) terbaca dan tampil di aplikasi.
