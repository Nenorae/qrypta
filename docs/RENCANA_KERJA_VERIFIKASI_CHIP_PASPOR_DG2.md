# RENCANA KERJA: PEMBACAAN FOTO CHIP PASPOR (`EF.DG2`) & VERIFIKASI KEBERHASILAN CHIP E-PASPOR INDONESIA

**Proyek:** Qrypta & Bali Tourist ID  
**Dokumen Rujukan:**
- [`docs/RENCANA_KERJA_ELIMINASI_FALLBACK_PALSU.md`](RENCANA_KERJA_ELIMINASI_FALLBACK_PALSU.md)
- [`docs/architecture/BEDAH_TEKNIS_BALI_TOURIST_ID_PATH1_TURIS_APP.md`](architecture/BEDAH_TEKNIS_BALI_TOURIST_ID_PATH1_TURIS_APP.md)
- [`docs/work/PHASE_8_NFC_PASSIVE_AUTH_REPORT.md`](work/PHASE_8_NFC_PASSIVE_AUTH_REPORT.md)
- [`docs/work/PHASE_9_LIVENESS_SIMULATION_REPORT.md`](work/PHASE_9_LIVENESS_SIMULATION_REPORT.md)
- [`docs/work/L4_E2E_TEST_SHEET.md`](work/L4_E2E_TEST_SHEET.md)
- [`docs/work/REALITY_GATE_STATUS.md`](work/REALITY_GATE_STATUS.md)

**Branch Kerja:** `fix/real-behavior`  
**Status Dokumen:** Rencana Kerja Final (Keputusan `K-1` s/d `K-4` Telah Ditetapkan — Siap Eksekusi)

---

## 0. RINGKASAN EKSEKUTIF & TUJUAN

### 0.1 Masalah yang Ingin Diselesaikan
Pengguna ingin memastikan secara pasti dan dapat dibuktikan bahwa proses pembacaan chip RFID/NFC e-Paspor (khususnya **e-Paspor Republik Indonesia**) **benar-benar berhasil** pada perangkat fisik. Karena e-Paspor menyimpan foto diri pemegang paspor di dalam chip (**Data Group 2 / `EF.DG2`**), menampilkan foto diri yang diekstrak langsung dari chip beserta bukti integritas kriptografisnya menjadi verifikasi visual paling kuat:
- Kamera OCR MRZ hanya membaca 2 baris teks optik di halaman biodata dan **tidak pernah** bisa memperoleh foto dari chip.
- Jika foto diri asli dari paspor berhasil diekstrak, didekode, cocok hash-nya dengan `EF.SOD`, dan tampil di layar aplikasi, maka terbuktilah bahwa jalur **ISO 14443-4 (`IsoDep`) -> BAC/PACE -> Secure Messaging -> `READ BINARY` -> ASN.1/ISO 19794-5 -> Passive Authentication** bekerja secara nyata.

### 0.2 Tujuan Teknis Rencana Kerja
1. Membaca `EF.DG2` (`File ID 0x0102`) secara lengkap dan andal melalui protokol APDU Secure Messaging (termasuk ukuran payload besar `10 KB – 40+ KB`).
2. Mem-parsing struktur BER-TLV `EF.DG2` (`0x75 -> 0x7F61 -> 0x7F60 -> 0x5F2E/0x7F2E`) dan header biometrik **ISO/IEC 19794-5** (`FAC\0`), lalu mendukung dekoding dua format gambar standar ICAO Doc 9303: **JPEG** dan **JPEG 2000 (`.jp2` / `.j2k`)**.
3. Menutup celah verifikasi kriptografis **Passive Authentication (PA)** pada kode saat ini agar bukan sekadar mencocokkan hash `DG1`, melainkan memverifikasi **hash `DG1` + hash `DG2`**, memverifikasi **tanda tangan digital `EF.SOD` secara matematis** dengan kunci publik Document Signer Certificate (DSC), dan membangun `CscaTrustStore` siap *drop-in* file `.der`/`.pem` di folder `assets/` dengan status jujur `UNVERIFIED_NO_TRUST_ANCHOR` bila sertifikat belum tersedia.
4. Menampilkan foto chip `DG2` sebagai bukti verifikasi pembacaan chip (`PassiveAuthStepView`) sekaligus menyimpannya secara **terenkripsi lokal di perangkat** untuk ditampilkan sebagai **foto profil aplikasi** (`BtidCardWidget` di `TabId`/`TabHome` dan header profil `TabProfile`) tanpa pernah mengirimkannya ke server/merchant (**Golden Rule R9**), serta tetap mempertahankan label `SIMULASI / DEMO` pada modul liveness (**R4**).
5. Menuntaskan verifikasi **Level L0, L1, dan L4 (perangkat Android NFC + e-Paspor Indonesia fisik)** pada skenario `E18`.

---

## 1. HASIL ANALISIS DOKUMENTASI (`@docs/`) VS KODE AKTUAL (`lib/`)

### 1.1 Jejak Perubahan Desain di `docs/`
1. **Fase awal prototipe** ([`rencana_pengerjaan_qryptaXezsigncore.md`](architecture/rencana_pengerjaan_qryptaXezsigncore.md) dan [`AUDIT_TEMUAN_KESALAHAN_DAN_FALLBACK_PALSU.md`](AUDIT_TEMUAN_KESALAHAN_DAN_FALLBACK_PALSU.md) §7): NFC & Passive Auth ditetapkan tetap dummy berbasis timer.
2. **Spesifikasi target sistem** ([`BEDAH_TEKNIS_BALI_TOURIST_ID_PATH1_TURIS_APP.md`](architecture/BEDAH_TEKNIS_BALI_TOURIST_ID_PATH1_TURIS_APP.md) §4 Fase A & §5 Tahap 2–3): secara eksplisit mensyaratkan pembacaan `EF.COM`, `EF.DG1`, **`EF.DG2` (foto wajah)**, dan `EF.SOD`, serta validasi ulang hash `DG1` dan `DG2` terhadap `EF.SOD`.
3. **Master Plan eliminasi fallback palsu** ([`RENCANA_KERJA_ELIMINASI_FALLBACK_PALSU.md`](RENCANA_KERJA_ELIMINASI_FALLBACK_PALSU.md) Keputusan `D-1` & Phase 8 §8.1 poin 3): mengubah NFC menjadi **REAL**, tetapi menjadikan `DG2` opsional:
   > *"Baca `EF.COM`, `DG1` (cocokkan dengan MRZ hasil OCR; beda = tolak), `EF.SOD`. `DG2` (foto wajah, JPEG2000) opsional: tampilkan hanya jika decoder tersedia; tidak diperlukan karena wajah tetap dummy."*
4. **Implementasi Phase 8 & Phase 10** ([`PHASE_8_NFC_PASSIVE_AUTH_REPORT.md`](work/PHASE_8_NFC_PASSIVE_AUTH_REPORT.md) & [`REALITY_GATE_STATUS.md`](work/REALITY_GATE_STATUS.md)):
   - Phase 8 hanya mengimplementasikan pembacaan `EF.COM`, `DG1`, dan `EF.SOD`.
   - Pengujian fisik **L4 (`E18`)** masih berstatus `PENDING HARDWARE` karena sebelumnya dikerjakan di server Linux headless memakai `MemoryIsoDepTransceiver`.
5. **Perbaikan uncommitted di working tree saat ini (`git diff` pada `fix/real-behavior`):**
   - Sudah ada pembaruan lokal pada `bac_crypto.dart`, `apdu_service.dart`, `nfc_passport_service.dart`, `nfc_passport_models.dart`, `mrz_parser.dart`, dan `app_failure.dart` untuk memperbaiki derivasi kunci BAC (memakai `rawDocumentNumber + checkDigit`, `rawBirthDate + checkDigit`, `rawExpiryDate + checkDigit`), derivasi kunci sesi `kIfd ^ kIcc`, Secure Messaging `DO'87`/`DO'97`/`DO'8E`, serta deteksi `EF.CardAccess` (`NfcPaceRequired`).

### 1.2 Katalog Gap Teknis Aktual yang Ditemukan di Kode Sumber
Dari inspeksi langsung kode di `lib/src/`, ditemukan **9 gap nyata** yang harus diselesaikan agar pembacaan chip e-Paspor Indonesia benar-benar berhasil, aman, dan terverifikasi lewat foto diri:

| ID Gap | Komponen & Lokasi | Kondisi Saat Ini | Dampak pada e-Paspor Indonesia |
| :--- | :--- | :--- | :--- |
| **G-01** | **Pembacaan `EF.DG2` belum dipanggil**<br>[`nfc_passport_service.dart`](../lib/src/features/authentication/data/nfc/nfc_passport_service.dart#L146-L195) | `ApduService.fileIdDg2` (`01 02`) ada di [`apdu_service.dart`](../lib/src/features/authentication/data/nfc/apdu_service.dart#L20), tetapi `readPassport()` hanya membaca `EF.COM`, `DG1`, dan `EF.SOD`. | Foto diri dari chip paspor tidak pernah diambil; verifikasi visual tidak mungkin dilakukan. |
| **G-02** | **Model & UI belum mendukung foto DG2 & foto profil**<br>[`nfc_passport_models.dart`](../lib/src/features/authentication/domain/models/nfc_passport_models.dart), [`passive_auth_step_view.dart`](../lib/src/features/authentication/presentation/widgets/passport_flow/passive_auth_step_view.dart#L28), [`btid_card_widget.dart`](../lib/src/features/verification/presentation/widgets/btid_card_widget.dart#L160-L175), [`tab_profile.dart`](../lib/src/features/home/presentation/tabs/tab_profile.dart#L179-L190) | `NfcReadStage` tidak memiliki tahap `readingDg2`. `PassportChipData` tidak memiliki `rawDg2` atau `faceImageBytes`. `PassiveAuthStepView` hanya mengecek `dgHashesMatched[1]`. `BtidCardWidget` dan `TabProfile._buildProfileHeader` hanya menampilkan ikon `Icons.person_rounded`. Belum ada penyimpanan foto terenkripsi lokal. | Tidak ada progres pembacaan DG2, tidak ada tampilan foto wajah pasca-baca chip, dan foto profil aplikasi masih ikon statis. |
| **G-03** | **Bug panjang ASN.1 & offset > 32 KB di `ApduService`**<br>[`apdu_service.dart`](../lib/src/features/authentication/data/nfc/apdu_service.dart#L97-L164), [`#L421-L434`](../lib/src/features/authentication/data/nfc/apdu_service.dart#L421-L434) | `_extractAsn1Length` hanya membaca 4 byte awal dan hanya mendukung length `<= 0x82` (fallback ke `1024` bila `0x83`). `readBinary` memakai `INS=0xB0` tanpa menjaga batas bit-8 `P1` (`offset > 32767` dianggap SFI oleh kartu). Tidak menangani status `6282` (EOF), `6Cxx`, atau adaptive chunk backoff saat `6700`. | File `DG2` (biasanya `10 KB – 40+ KB`) berisiko terpotong, gagal di akhir file (`6282`), atau melambat karena chunk 128 byte yang tidak adaptif (~150–300 roundtrip APDU sehingga rawan `NfcTagLost`). |
| **G-04** | **Belum ada parser `EF.DG2` & decoder JPEG/JPEG 2000** | Belum ada parser BER-TLV `0x75 -> 0x7F61 -> 0x7F60 -> 0x5F2E/0x7F2E`, parser header ISO 19794-5 (`FAC\0`), maupun decoder JPEG 2000. | Flutter `Image.memory` hanya mendukung JPEG/PNG secara bawaan dan **gagal mendekode JPEG 2000 (`.jp2`/`.j2k`)** yang sering digunakan pada chip e-Paspor ICAO. |
| **G-05** | **Verifikasi tanda tangan kriptografis `EF.SOD` belum dijalankan**<br>[`passive_auth_service.dart`](../lib/src/features/authentication/data/nfc/passive_auth_service.dart#L132-L148) | `verifyPassiveAuthentication()` hanya memeriksa `if (parsedSod.signatureBytes.isEmpty)` — **belum memverifikasi RSA/ECDSA signature** `EF.SOD` atas `DER(SET(signedAttrs))` menggunakan kunci publik DSC. | Chip palsu dengan `signatureBytes` sembarang tetap lolos selama panjangnya `> 0`. |
| **G-06** | **`SodParser` belum mengekstrak public key & rentan X.509 v1**<br>[`sod_parser.dart`](../lib/src/features/authentication/data/nfc/sod_parser.dart#L229-L283) | `_extractDscCertificate` mengasumsikan `TBSCertificate` selalu punya field `version` di indeks 0, tidak mengekstrak `subjectPublicKey`, dan fallback ke `DateTime.now()` saat parse waktu gagal. `signedAttrs` juga masih ber-tag `0xA0` bukan `0x31` (`SET OF`). | Tidak memungkinkan verifikasi matematis RSA/ECDSA atas DSC dan `SignerInfo`. |
| **G-07** | **`CscaTrustStore` masih memakai placeholder & belum mendukung drop-in assets**<br>[`csca_trust_store.dart`](../lib/src/features/authentication/data/nfc/csca_trust_store.dart#L30-L87) | Entry `'IDN'` (dan negara lain) hanya berisi string metadata & `thumbprintSha256` placeholder dengan `rawPublicKey: null`, serta belum bisa membaca sertifikat `.der`/`.pem` dari `assets/`. | Tidak ada verifikasi rantai kriptografi `CSCA -> DSC`; status `genuine` saat ini menipu karena hanya mengecek kode negara ada di `Map` statis. |
| **G-08** | **Silent fallback di `_parseEfCom` & parser rapuh di `_parseDg1Mrz`**<br>[`nfc_passport_service.dart`](../lib/src/features/authentication/data/nfc/nfc_passport_service.dart#L298-L367) | `_parseEfCom` mengembalikan `[1, 2, 14]` bila tag bukan `0x60`. `_parseDg1Mrz` mencari karakter `'P'`/`'I'`/`'A'` di seluruh byte `DG1` termasuk header TLV (berisiko salah jika panjang TLV kebetulan `0x50`/`0x49`/`0x41`). | Bisa menyembunyikan respons chip rusak atau salah memotong MRZ `DG1`. |
| **G-09** | **Hardcode tersisa di `TabId` / `TabProfile` & flag cleartext di `AndroidManifest.xml`**<br>[`tab_id.dart`](../lib/src/features/home/presentation/tabs/tab_id.dart#L227), [`tab_profile.dart`](../lib/src/features/home/presentation/tabs/tab_profile.dart#L206), [`AndroidManifest.xml`](../android/app/src/main/AndroidManifest.xml#L12) | `TabId._showSecurityDetails` masih hardcode `'HM Passport Office (UK CSCA Anchor)'`. `TabProfile` masih hardcode ikon bendera `'🇬🇧'` dan dialog SIM `'United Kingdom (DVLA)'`. `AndroidManifest.xml` memiliki perubahan lokal `android:usesCleartextTraffic="true"`. | Tampilan detail PKI dan profil di aplikasi tidak mencerminkan paspor Indonesia yang dipindai; `usesCleartextTraffic="true"` akan digagalkan oleh `check_apk_release.sh`. |

---

## 2. ARSITEKTUR TARGET & ATURAN WAJIB (GOLDEN RULES)

### 2.1 Alur Verifikasi End-to-End Baru

```mermaid
sequenceDiagram
    autonumber
    actor User as Pemegang Paspor
    participant OCR as MrzScannerScreen (Phase 5A)
    participant Flow as PassportVerificationFlowScreen
    participant NFC as NfcPassportService
    participant APDU as ApduService (ISO-SM)
    participant DG2 as Dg2Parser & ImageDecoder
    participant PA as PassiveAuthService + CSCA
    participant Vault as PassportPhotoVault (AES-GCM)
    participant UI as PassiveAuthStepView / Profil

    User->>OCR: Scan MRZ paspor (atau Input Manual ICAO)
    OCR-->>Flow: MrzParseResult (rawDocNum, rawDob, rawExp + check digits)
    Flow->>NFC: startPhysicalScanningSession(cameraMrz)
    NFC->>APDU: Cek EF.CardAccess (011C) + SELECT AID (A0000002471001)
    NFC->>APDU: GET CHALLENGE + EXTERNAL AUTHENTICATE (BAC)
    Note over NFC,APDU: Jika 6982 & PACE-only -> NfcPaceRequired (atau Fase 5 PACE)
    NFC->>APDU: Read EF.COM (011E) -> verifikasi DG1 & DG2 tersedia
    NFC->>APDU: Read EF.DG1 (0101) -> parse TLV 61/5F1F -> cross-check OCR MRZ
    NFC->>APDU: Read EF.DG2 (0102) -> chunked + progress callback
    NFC->>APDU: Read EF.SOD (011D) -> raw CMS SignedData
    NFC->>DG2: Ekstrak BDB (ISO 19794-5) + decode JPEG / JPEG 2000
    DG2-->>NFC: faceImageBytes + metadata (format, dimensi, ukuran)
    NFC->>PA: verifyPassiveAuthentication(rawSod, {1: dg1, 2: dg2}, country)
    PA->>PA: 1. Parse CMS & DSC (RSA/ECDSA SPKI)
    PA->>PA: 2. Cek SHA(eContent) == messageDigest
    PA->>PA: 3. Cek SHA(DG1) & SHA(DG2) == LDSSecurityObject
    PA->>PA: 4. Verifikasi tanda tangan digital SOD oleh DSC
    PA->>PA: 5. Cek drop-in CSCA (assets/certs/csca/) -> jika kosong: UNVERIFIED_NO_TRUST_ANCHOR
    PA-->>Flow: PassportChipData (DG1, DG2 photo, EF.SOD, PassiveAuthResult)
    Flow->>UI: Tampilkan Foto Wajah Chip (DG2) + Data DG1 + Status PA/PKI
    Flow->>Vault: Simpan foto terenkripsi AES-256-GCM lokal (kunci di FlutterSecureStorage)
    Vault-->>UI: Render sebagai Foto Profil di BtidCardWidget (TabId/TabHome) & TabProfile
```

### 2.2 Kepatuhan terhadap Golden Rules Proyek (`R1–R9`)
- **R1 (Tanpa `catch` penelan error):** Setiap kegagalan pembacaan `DG2`, parsing TLV, dekoding gambar, atau baca/tulis vault terenkripsi lokal harus dilempar sebagai `AppFailure` bertipe atau ditangani dengan fallback UI jujur (ikon profil default bila foto belum ada, bukan foto palsu).
- **R2 (Sukses hanya setelah otoritatif):** Status `"Chip Valid & Terbaca"` hanya boleh muncul jika BAC/SM sukses, `DG1` cocok dengan MRZ kamera, hash `DG1` & `DG2` cocok terhadap `EF.SOD`, dan signature `EF.SOD` oleh DSC valid.
- **R4 (Liveness tetap berlabel SIMULASI):** Penampilan foto `DG2` bertujuan membuktikan keberhasilan **pembacaan chip NFC** dan sebagai foto profil lokal pemilik. Tahap `LivenessStepView` (Step 3) **tetap** berlabel `SIMULASI / DEMO` dan menghasilkan `liveness: {mode: "SIMULATED", verified: false}` sampai ada SDK Face Recognition 1:1 bersertifikasi nyata. Jangan pernah memunculkan teks `"biometric verified"` atau `"genuine biometric"` di `lib/` (dijaga Check 13 `tools/reality_guard.sh`).
- **R9 (Privasi & Zero-PII keluar perangkat):**
  - Foto `DG2` disimpan **hanya secara lokal terenkripsi di perangkat** (AES-256-GCM dengan kunci di `FlutterSecureStorage` / Android Keystore) untuk ditampilkan sebagai foto profil pemegang di `BtidCardWidget` dan `TabProfile`.
  - **Dilarang keras** mengirim byte/base64 foto `DG2` atau MRZ mentah ke `ezsign-core` (`BtidIssuanceService.issueCredential`, `VerificationTransactionService`, audit log, maupun merchant consent).
  - **Dilarang keras** mencetak byte/base64 foto `DG2` atau teks MRZ mentah ke `developer.log()` / `print()`.
  - **Dilarang keras** memasukkan foto paspor pribadi asli ke repository Git atau `test/fixtures/` (pengujian L1 memakai gambar sintetis terprogram).

---

## 3. KEPUTUSAN ARSITEKTUR FINAL (DISETUJUI)

Keputusan berikut telah ditetapkan oleh pemilik proyek sebagai acuan implementasi:

| ID | Aspek Keputusan | Keputusan Final | Implikasi Implementasi |
| :--- | :--- | :--- | :--- |
| **K-1** | **Penyimpanan foto `DG2` & foto profil** | **Disimpan terenkripsi lokal & ditampilkan sebagai foto profil aplikasi** | Membangun `PassportPhotoStorageService` (enkripsi AES-256-GCM di file lokal privat aplikasi dengan kunci simetris tersimpan di `FlutterSecureStorage` / Keystore). Ditampilkan pada `PassiveAuthStepView`, `LivenessStepView` (referensi), `BtidCardWidget` (`TabId`, `BtidIssuedScreen`, mini card `TabHome`), dan `TabProfile`. Wajib ikut terhapus saat `clearCredential()` dan tidak pernah dikirim ke server/merchant (R9). |
| **K-2** | **Dukungan format gambar `DG2`** | **Opsi A (Direkomendasikan): Full Dual Decoder (JPEG + JPEG 2000)** | Mendukung payload `JPEG` langsung via `dart:ui` (`Image.memory`) dan payload `JPEG 2000` (`.jp2` / `.j2k`) via decoder native Android OpenJPEG (`MethodChannel`), dikonversi ke format siap render lokal agar mulus di seluruh layar profil. |
| **K-3** | **Penanganan BAC vs PACE** | **Opsi A (Direkomendasikan): Uji BAC dulu, PACE-GM sebagai fase lanjutan kondisional** | Menggunakan jalur BAC yang sudah diperkuat + deteksi `EF.CardAccess` (`NfcPaceRequired`). Fase 5 (`PACE-ECDH-GM`) hanya dieksekusi jika hasil uji fisik L4 (`E18`) terhadap e-Paspor Indonesia menolak BAC. |
| **K-4** | **CSCA Trust Anchor & status PA** | **Status jujur `UNVERIFIED_NO_TRUST_ANCHOR` bila belum ada cert, dengan `CscaTrustStore` siap drop-in `.der`/`.pem` di `assets/`** | Menghapus seluruh placeholder palsu di `CscaTrustStore`. Membangun pemuat sertifikat X.509 otomatis via `AssetManifest` dari folder `assets/certs/csca/` yang mendukung drop-in file `.der`, `.cer`, `.crt`, dan `.pem` (sertifikat publik) tanpa mengubah satu baris pun logika verifikasi di masa mendatang. |

---

## 4. RINCIAN RENCANA KERJA BERTAHAP

### FASE 1: Hardening Protokol APDU, Reader `DG2`, & Perbaikan Parser `EF.COM`/`DG1`
**Target File:**
- [`lib/src/features/authentication/data/nfc/apdu_service.dart`](../lib/src/features/authentication/data/nfc/apdu_service.dart)
- [`lib/src/features/authentication/data/nfc/iso_dep_transceiver.dart`](../lib/src/features/authentication/data/nfc/iso_dep_transceiver.dart)
- [`lib/src/features/authentication/data/nfc/nfc_passport_service.dart`](../lib/src/features/authentication/data/nfc/nfc_passport_service.dart)
- [`lib/src/features/authentication/domain/models/nfc_passport_models.dart`](../lib/src/features/authentication/domain/models/nfc_passport_models.dart)

**Langkah Teknis Rinci:**
1. **Perbaiki `_extractAsn1Length` dan header probing di `ApduService.readFullElementaryFile`:**
   - Ubah pembacaan awal dari `4` byte menjadi `8` byte (atau baca `1..8` byte adaptif jika file kecil), sehingga dapat mem-parse tag 1-byte maupun 2-byte (`0x5Fxx` / `0x7Fxx`) serta panjang BER-TLV `0x81` (1 byte), `0x82` (2 byte, hingga 64 KB), dan `0x83` (3 byte, `> 64 KB`).
   - Kembalikan struktur `({int totalLength, int headerLength})` dari fungsi helper parsing panjang ASN.1 agar tidak ada pemotongan byte dan tidak ada fallback ke panjang acak (`256`/`512`/`1024`) ketika header tidak lengkap — jika rusak, lempar `NfcApduException`.
2. **Dukung Adaptive Chunking, Progres Byte, & `READ BINARY` untuk File Besar (`DG2`):**
   - Tambahkan parameter opsional `void Function(int bytesRead, int totalBytes)? onChunkProgress` pada `readFullElementaryFile`.
   - Tambahkan properti `Future<int> getMaxChunkSize()` pada `IsoDepTransceiver` (di `NfcManagerIsoDepTransceiver`, query `_isoDepAndroid.getMaxTransceiveLength()` dikurangi margin Secure Messaging ~32 byte dan batasi pada rentang aman `64..224` byte agar tidak memicu APDU buffer overflow di chip paspor).
   - Implementasikan **backoff ukuran chunk otomatis**: jika `readBinary` menerima `6700` (Wrong Length) atau timeout transceive, turunkan ukuran chunk (`224 -> 128 -> 112 -> 64 -> 32`) secara otomatis sebelum gagal.
   - Tangani **SW `0x62 0x82`** (Warning: End of file reached before reading `Le` bytes) di `_unwrapSecureMessaging` / `_assertStatusWord` agar tidak melempar exception bila kartu mengembalikan data parsial sah pada akhir file; kembalikan payload yang sudah didekripsi dan akhiri pembacaan bila sudah mencapai panjang total.
   - Tangani **SW `0x6C XX`** (Wrong `Le`, exact length `XX` available) dengan mengulang perintah `READ BINARY` memakai `Le = XX`.
   - Untuk file berpotensi `> 32767` byte (`offset >= 0x8000`): tambahkan `readBinaryExtendedOffset` menggunakan odd-INS `0xB1` + Data Object `0x54` (offset BER-TLV) sesuai ISO/IEC 7816-4, dengan fallback error jelas `NfcApduException` jika kartu menolak `0xB1` (`6D00`/`6E00`).
3. **Tambahkan pembacaan `DG2` ke `NfcPassportService.readPassport()`:**
   - Tambahkan `NfcReadStage.readingDg2` di `nfc_passport_models.dart` dengan pembobotan progres realistis (misal: `checkingHardware=0.05`, `waitingForPassport=0.15`, `establishingSecureChannel=0.30`, `readingEfCom=0.40`, `readingDg1=0.50`, `readingDg2=0.55..0.88`, `readingEfSod=0.95`, `completed=1.0`).
   - Di `readPassport()`:
     1. Baca `EF.COM`, pastikan validasi ketat TLV Tag `0x60` (hapus fallback diam-diam `[1, 2, 14]`). Cek apakah tag `0x02` (`DG2`) tercantum di `EF.COM`.
     2. Baca `DG1`, parse secara ketat via TLV `Tag 0x61 -> Tag 0x5F1F -> 88 bytes` (hapus pencarian naif `'P'`/`'I'`/`'A'` di byte mentah TLV), lalu lakukan `checkMrzConsistency(cameraMrz, chipMrz)`.
     3. Baca `DG2` (`ApduService.fileIdDg2`) dengan melaporkan progres real-time `"Reading passport portrait photo (DG2): X / Y KB..."`.
     4. Baca `EF.SOD`.
     5. Jalankan Passive Authentication atas **kedua Data Group**: `dataGroups: {1: dg1Bytes, 2: dg2Bytes}`.

---

### FASE 2: Parser `EF.DG2` (ICAO 9303 / ISO 19794-5) & Decoder Dual-Format (JPEG + JPEG 2000) [K-2]
**File Baru & Perubahan:**
- `lib/src/features/authentication/data/nfc/dg2_parser.dart`
- `lib/src/features/authentication/data/nfc/passport_image_decoder.dart`
- Implementasi native Android decoder JPEG 2000: `android/app/src/main/kotlin/com/example/qrypta/MainActivity.kt` (atau kelas channel khusus `PassportImagePlugin.kt`) + dependensi Android JP2 / OpenJPEG di [`android/app/build.gradle.kts`](../android/app/build.gradle.kts) dan aturan R8 di [`android/app/proguard-rules.pro`](../android/app/proguard-rules.pro).

**Langkah Teknis Rinci:**
1. **Implementasi `Dg2Parser` (`dg2_parser.dart`):**
   - Buat parser BER-TLV rekursif/iteratif yang mendukung tag 1-byte (`0x75`, `0x02`, `0xA1`) dan tag 2-byte (`0x7F61`, `0x7F60`, `0x5F2E`, `0x7F2E`) serta length `0x81`, `0x82`, `0x83`.
   - Ekstrak alur standar ICAO Doc 9303 Part 10:
     - Verifikasi outer Tag `0x75`.
     - Masuk ke Tag `0x7F61` (*Biometric Information Group Template*), baca jumlah instance pada Tag `0x02`.
     - Iterasi Tag `0x7F60` (*Biometric Information Template*), cari Tag `0x5F2E` atau `0x7F2E` (*Biometric Data Block / BDB*).
   - Parse struktur **ISO/IEC 19794-5** di dalam BDB:
     - Verifikasi Record Header `FAC\0` (`0x46 0x41 0x43 0x00`), versi (`010\0`), record length, dan number of facial images.
     - Baca `Facial Information Block` (20 byte, berisi `numberOfFeaturePoints` pada byte 4–5 dan metadata wajah).
     - Lewati `numberOfFeaturePoints × 8` byte.
     - Baca `Image Information Block` (12 byte): `imageDataType` (`0x00` = JPEG, `0x01` = JPEG 2000), `width` (uint16 BE), `height` (uint16 BE), `colorSpace`, dll.
     - Ekstrak payload gambar mentah dari offset setelah `Image Information Block` sampai akhir BDB.
   - **Deteksi Ganda (Magic Bytes Verification):**
     - Validasi magic bytes pada payload gambar hasil potong:
       - **JPEG:** diawali `0xFF 0xD8 0xFF` (akhiran `0xFF 0xD9` bila utuh).
       - **JPEG 2000 JP2 container:** diawali `0x00 0x00 0x00 0x0C 0x6A 0x50 0x20 0x20` (`jP  `).
       - **JPEG 2000 Codestream (J2K/J2C):** diawali `0xFF 0x4F 0xFF 0x51`.
     - Sebagai fallback parser offset bila ditemukan variasi header BDB non-standar dari vendor chip tertentu: pindai `0xFF 0xD8 0xFF` / signature JP2/J2K di dalam blok `0x5F2E`/`0x7F2E` **hanya setelah** header `FAC\0` terkonfirmasi (jangan pernah menebak byte acak di luar blok BDB).
   - Output `ParsedDg2`:
     - `rawImageBytes` (`Uint8List`)
     - `imageFormat` (`PassportFaceImageFormat`: `jpeg`, `jpeg2000Jp2`, `jpeg2000Codestream`, `unknown`)
     - `width` (`int?`), `height` (`int?`)
     - `bdbSizeBytes` (`int`)
2. **Implementasi `PassportImageDecoder` (`passport_image_decoder.dart`) + Native Android OpenJPEG:**
   - Jika `imageFormat == PassportFaceImageFormat.jpeg`:
     - Verifikasi integritas gambar melalui `ui.instantiateImageCodec(rawImageBytes)` di Dart agar memastikan file JPEG tidak terpotong/korup sekaligus membaca dimensi piksel aktual (`frame.image.width`, `height`).
     - Kembalikan bytes JPEG siap pakai untuk `Image.memory` dan penyimpanan terenkripsi lokal.
   - Jika `imageFormat == jpeg2000Jp2` atau `jpeg2000Codestream`:
     - Panggil channel native Android `MethodChannel('com.example.qrypta/passport_image')` method `decodeJpeg2000ToPng(Uint8List jp2Bytes)` yang menjalankan dekoder **OpenJPEG** (`libopenjp2` / `jp2-android`) di background thread (`Dispatchers.IO`) dan mengonversi hasilnya menjadi byte **PNG** (lossless) atau **JPEG** berkualitas tinggi siap render di Flutter dan siap disimpan ke vault lokal.
     - Tambahkan rule `-keep` pada `android/app/proguard-rules.pro` agar kelas bridge JP2 tidak di-strip oleh R8 saat `flutter build apk --release`.
     - Jika dijalankan di environment unit test headless tanpa channel native, injeksikan interface `Jpeg2000PlatformDecoder` agar dapat diuji di L1; dan jika runtime gagal decode, kembalikan status terstruktur `decodeSupported = false` dengan pesan diagnostik jelas (bukan crash dan bukan gambar palsu).
3. **Perbarui `PassportChipData` (`nfc_passport_models.dart`):**
   - Tambahkan field: `rawDg2`, `rawFaceImageBytes`, `displayableFaceImageBytes` (JPEG atau PNG hasil konversi dari JP2), `faceImageFormat`, `faceWidth`, `faceHeight`, `faceDecodeError`.

---

### FASE 3: Penguatan Passive Authentication Nyata & `CscaTrustStore` Siap Drop-In `.der`/`.pem` [K-4]
**Target File & Direktori:**
- [`lib/src/features/authentication/data/nfc/sod_parser.dart`](../lib/src/features/authentication/data/nfc/sod_parser.dart)
- [`lib/src/features/authentication/data/nfc/passive_auth_service.dart`](../lib/src/features/authentication/data/nfc/passive_auth_service.dart)
- [`lib/src/features/authentication/data/nfc/csca_trust_store.dart`](../lib/src/features/authentication/data/nfc/csca_trust_store.dart)
- [`pubspec.yaml`](../pubspec.yaml) & direktori baru `assets/certs/csca/` (`.gitkeep` + `README.md` petunjuk drop-in)

**Langkah Teknis Rinci:**
1. **Perbaiki `SodParser` (`sod_parser.dart`):**
   - Perbaiki `_extractDscCertificate` agar memeriksa tag elemen pertama `TBSCertificate`:
     - Jika elemen[0] bertag `0xA0` (`[0] EXPLICIT version`), maka `version` ada di indeks 0 dan `serialNumber` di indeks 1, `signature` di 2, `issuer` di 3, `validity` di 4, `subject` di 5, `subjectPublicKeyInfo` di 6.
     - Jika tidak (X.509 v1), `serialNumber` ada di indeks 0, `issuer` di 2, `validity` di 3, `subject` di 4, `subjectPublicKeyInfo` di 5.
   - Ekstrak **SubjectPublicKeyInfo (SPKI)** lengkap dari sertifikat X.509 (mendukung **RSA** `1.2.840.113549.1.1.1` dan **ECDSA** `1.2.840.10045.2.1` dengan OID kurva NIST `P-256`/`P-384`/`P-521` dan Brainpool `P256r1`/`P384r1`/`P512r1` yang lazim dipakai di e-Paspor global & Indonesia).
   - Simpan `rawTbsCertificate` dan `certSignatureBytes` + `certSignatureAlgoOid` pada `DscCertificate`.
   - Untuk `signedAttrs` CMS RFC 5652 §5.4: saat menyimpan bytes yang akan diverifikasi tanda tangannya, ganti outer tag `0xA0` menjadi `0x31` (`SET OF`) dalam byte DER agar hash verifikasi tanda tangan CMS sesuai standar internasional.
   - Hapus fallback `DateTime.now()` saat parsing `notBefore`/`notAfter` gagal; lempar `ValidationFailure`.
2. **Implementasikan Verifikasi Signature Nyata di `PassiveAuthService` (`passive_auth_service.dart`):**
   - **Tahap 3 (Data Group Hash):** Hitung digest (`SHA-1` / `SHA-224` / `SHA-256` / `SHA-384` / `SHA-512` sesuai `ldsHashAlgorithmOid`) untuk **`DG1` dan `DG2`**, lalu cocokkan dengan `parsedSod.dataGroupHashes[1]` dan `parsedSod.dataGroupHashes[2]`. Tambahkan dukungan OID `SHA-224` (`2.16.840.1.101.3.4.2.4`).
   - **Tahap 4 (DSC Signature over `EF.SOD`):** Verifikasi secara matematis tanda tangan `parsedSod.signatureBytes` atas `DER(SET(signedAttrs))` menggunakan kunci publik DSC dari SPKI:
     - RSA PKCS#1 v1.5 (`sha1WithRSAEncryption`, `sha256WithRSAEncryption`, `sha384WithRSAEncryption`, `sha512WithRSAEncryption`).
     - RSA-PSS (`id-RSASSA-PSS`, `1.2.840.113549.1.1.10`).
     - ECDSA (`ecdsa-with-SHA256`, `ecdsa-with-SHA384`, `ecdsa-with-SHA512`, `ecdsa-with-SHA1`).
     - Jika tanda tangan tidak valid, kembalikan `PassiveAuthStatus.signatureInvalid` (`isValid: false`).
   - **Tahap 5 (Verifikasi Rantai DSC -> CSCA dengan Fallback Jujur `UNVERIFIED_NO_TRUST_ANCHOR`):**
     - Pastikan `CscaTrustStore.ensureLoaded()` sudah memuat sertifikat dari `assets/certs/csca/`.
     - Cari seluruh kandidat sertifikat CSCA pada `CscaTrustStore` yang cocok dengan `issuingCountry` (dan/atau kecocokan `issuer DN` dari DSC) yang memiliki `rawPublicKey != null`.
     - Verifikasi tanda tangan `dscCertificate.certSignatureBytes` atas `dscCertificate.rawTbsCertificate` menggunakan kunci publik CSCA kandidat (`CscaCertificate`), serta periksa masa berlaku sertifikat CSCA (`isValidAt`).
     - **Status Jujur:**
       - Jika minimal satu sertifikat CSCA valid memverifikasi tanda tangan DSC secara matematis -> kembalikan `PassiveAuthStatus.genuine` (`isValid: true`).
       - Jika **belum ada** sertifikat CSCA publik di `assets/certs/csca/` untuk negara tersebut -> kembalikan `PassiveAuthStatus.unverifiedNoTrustAnchor` (`isValid: true` untuk integritas matematis chip & DSC, namun trust anchor belum terverifikasi).
       - Jika sertifikat CSCA untuk issuer/negara tersedia namun verifikasi tanda tangan DSC terhadap seluruh kandidat CSCA **gagal** -> kembalikan `PassiveAuthStatus.signatureInvalid` (`isValid: false`).
3. **Arsitektur Drop-In `CscaTrustStore` (`csca_trust_store.dart` + `assets/certs/csca/`):**
   - **Hapus seluruh entry placeholder dummy non-specimen** (`IDN`, `GBR`, `USA`, `AUS`, `DEU`, `SGP` yang saat ini memakai `thumbprintSha256` dummy dengan `rawPublicKey: null`), sehingga tidak pernah ada status `genuine` palsu tanpa sertifikat asli. Pertahankan kemampuan registrasi programatik `registerCscaCertificate(...)` untuk unit test L1 (`UTO` specimen di test).
   - Daftarkan direktori `- assets/certs/csca/` di `pubspec.yaml` dan buat file `assets/certs/csca/.gitkeep` serta `assets/certs/csca/README.md` agar `flutter build` tetap sukses walau belum ada sertifikat yang di-drop.
   - Implementasikan `Future<void> loadFromAssetBundle([AssetBundle? bundle])` secara idempoten:
     1. Baca `AssetManifest.loadFromAssetBundle(bundle ?? rootBundle)` dan saring semua path asset berawalan `assets/certs/csca/` dengan ekstensi `.der`, `.cer`, `.crt`, atau `.pem` (case-insensitive).
     2. **Parser `.der`/`.cer`/`.crt`:** baca bytes ASN.1 X.509 langsung.
     3. **Parser `.pem`:** decode UTF-8, deteksi dan **tolak keras (`ValidationFailure`)** jika mengandung label `PRIVATE KEY` (penegakan R9), ekstrak semua blok `-----BEGIN CERTIFICATE----- ... -----END CERTIFICATE-----` (mendukung multi-cert dalam satu file bundle `.pem`), lalu decode Base64 ke bytes DER.
     4. **Parser X.509 CSCA Otomatis:** dari bytes DER sertifikat, ekstrak `Subject DN` (termasuk field `C=` mis. `ID` -> dipetakan otomatis ISO alpha-2 ke ICAO alpha-3 `IDN`, plus `O=` / `CN=`), `validity` (`notBefore`, `notAfter`), `SubjectPublicKeyInfo` (`RSA`/`ECDSA`), dan hitung `SHA-256` thumbprint asli.
     5. Simpan dalam daftar `List<CscaCertificate>` per `countryCode` (mendukung beberapa generasi/rotasi sertifikat CSCA RI sekaligus).
     6. Dengan desain ini, di kemudian hari Anda cukup menyalin file `csca_indonesia.der` atau `csca_indonesia.pem` ke `assets/certs/csca/` lalu rebuild aplikasi — tanpa mengubah satu baris kode pun di Dart.

---

### FASE 4: Penyimpanan Foto Terenkripsi Lokal, Foto Profil Aplikasi, & Kepatuhan Privasi [`K-1`]
**File Baru & Perubahan:**
- **File Baru:** `lib/src/features/authentication/data/nfc/passport_photo_storage_service.dart` (Vault terenkripsi AES-256-GCM lokal)
- [`lib/src/features/authentication/presentation/providers/btid_provider.dart`](../lib/src/features/authentication/presentation/providers/btid_provider.dart) (tambah `passportPhotoStorageProvider`, `localPassportPhotoProvider`, dan pembersihan foto saat `clearCredential()`)
- [`lib/src/core/data/models/btid_credential_model.dart`](../lib/src/core/data/models/btid_credential_model.dart) (tambah field metadata non-PII `passportAuthSummary` opsional agar status PA/CSCA di `TabId` tidak hardcoded)
- [`lib/src/features/authentication/presentation/widgets/passport_flow/nfc_step_view.dart`](../lib/src/features/authentication/presentation/widgets/passport_flow/nfc_step_view.dart)
- [`lib/src/features/authentication/presentation/widgets/passport_flow/passive_auth_step_view.dart`](../lib/src/features/authentication/presentation/widgets/passport_flow/passive_auth_step_view.dart)
- [`lib/src/features/authentication/presentation/widgets/passport_flow/pki_security_modal.dart`](../lib/src/features/authentication/presentation/widgets/passport_flow/pki_security_modal.dart)
- [`lib/src/features/authentication/presentation/widgets/passport_flow/liveness_step_view.dart`](../lib/src/features/authentication/presentation/widgets/passport_flow/liveness_step_view.dart)
- [`lib/src/features/authentication/presentation/screens/passport_verification_flow_screen.dart`](../lib/src/features/authentication/presentation/screens/passport_verification_flow_screen.dart)
- [`lib/src/features/authentication/presentation/screens/btid_issued_screen.dart`](../lib/src/features/authentication/presentation/screens/btid_issued_screen.dart)
- [`lib/src/features/verification/presentation/widgets/btid_card_widget.dart`](../lib/src/features/verification/presentation/widgets/btid_card_widget.dart)
- [`lib/src/features/home/presentation/tabs/tab_id.dart`](../lib/src/features/home/presentation/tabs/tab_id.dart)
- [`lib/src/features/home/presentation/tabs/tab_profile.dart`](../lib/src/features/home/presentation/tabs/tab_profile.dart)
- [`android/app/src/main/AndroidManifest.xml`](../android/app/src/main/AndroidManifest.xml) (bersihkan `android:usesCleartextTraffic="true"` dari manifest utama)

**Langkah Teknis Rinci:**
1. **`PassportPhotoStorageService` (Enkripsi Lokal AES-256-GCM):**
   - Jangan menyimpan byte foto langsung di Hive `btid_credential_box` maupun `SharedPreferences` polos.
   - Gunakan master key 256-bit acak yang dibuat sekali dengan `Random.secure()` dan disimpan di `FlutterSecureStorage` (key `'passport_photo_aes_key_v1'`, dilindungi Android Keystore / iOS Keychain).
   - Enkripsi bytes foto `displayableFaceImageBytes` (JPEG atau PNG hasil decode JP2) menggunakan **AES-256-GCM** (`pointycastle` `GCMBlockCipher(AESEngine())` dengan nonce/IV 12-byte unik per penyimpanan + auth tag 128-bit) lalu tulis ke file lokal privat aplikasi (`getApplicationDocumentsDirectory()/vault/passport_profile.enc`).
   - Pastikan saat `savePhoto()` menulis file, **tidak ada** file gambar mentah tidak terenkripsi yang tertinggal di disk/cache sementara.
   - Sediakan `loadPhoto()` (dekripsi ke RAM untuk `MemoryImage`), `hasPhoto()`, dan `deletePhoto()` (dipanggil otomatis di `BtidCredentialNotifier.clearCredential()` dan saat reset akun).
   - Hubungkan ke Riverpod melalui `localPassportPhotoProvider` (`FutureProvider<Uint8List?>` / `AsyncValue<Uint8List?>`) yang di-invalidate otomatis saat `savePhoto()` atau `clearCredential()`.
2. **Integrasi Alur Onboarding (`PassportVerificationFlowScreen` -> `BtidIssuedScreen`):**
   - Di `PassportVerificationFlowScreen`: setelah `readPassport()` berhasil dan user melanjutkan sampai `Issue my Tourist ID`, simpan `displayableFaceImageBytes` ke `PassportPhotoStorageService` (serta simpan ringkasan metadata PA non-PII `issuingCountry`, `paStatus`, `dscSerial`, `cscaCountry` ke `BtidIssuedScreen` -> `BtidCredentialModel`).
   - Pastikan `BtidIssuanceService.issueCredential()` (`POST /credentials/btid`) dan `VerificationTransactionService` **TIDAK PERNAH** menerima atau mengirim byte foto maupun raw MRZ (**Golden Rule R9**).
3. **Antarmuka Verifikasi Chip (`NfcStepView`, `PassiveAuthStepView`, `PkiSecurityModal`, `LivenessStepView`):**
   - **`NfcStepView`:** Tampilkan progres eksplisit pembacaan foto (`"Membaca foto wajah dari chip paspor (DG2)... 14.2 / 22.8 KB"`) dan pesan diagnostik khusus jika `NfcPaceRequired`.
   - **`PassiveAuthStepView` (Bukti Langsung Pembacaan Chip):**
     - Tambahkan kartu **Passport Chip Verification Proof** di atas rantai PKI:
       - Foto wajah asli dari `DG2` (`Image.memory`), rasio portrait paspor.
       - Biodata dari `DG1` (`fullName`, `issuingCountry`, `passportMasked`, DOB, Expiry).
       - Badge teknis: format (`JPEG` / `JPEG 2000 -> PNG`), dimensi piksel, ukuran byte `DG2`, durasi baca, serta status **`DG1 Hash ✅`** dan **`DG2 Hash ✅`**.
       - Fallback jujur jika `faceDecodeError != null` (tampilkan hash & metadata `DG2` tanpa gambar palsu).
     - Perbarui 4-node PKI Trust Chain agar menyebut `DG1 & DG2 hashes matched SOD`, hasil verifikasi kriptografis tanda tangan DSC nyata, dan status jujur `UNVERIFIED_NO_TRUST_ANCHOR` vs `VALIDATED · GENUINE`.
   - **`PkiSecurityModal`:** Tambahkan baris `LDS Version`, `Data Groups Present`, `DG1 Hash Status`, `DG2 Hash Status`, `DG2 Format & Size`, dan `Read Duration`.
   - **`LivenessStepView`:** Tampilkan thumbnail kecil **"Foto Chip Paspor (DG2)"** sebagai referensi visual di samping viewfinder simulasi, **sambil tetap mempertahankan** lencana permanen `SIMULASI / DEMO`, watermark `SIMULASI`, dan teks disclaimer `Biometrik TIDAK diverifikasi` (**Golden Rule R4** & Check 13 Reality Guard).
4. **Tampilan sebagai Foto Profil di Aplikasi (`BtidCardWidget`, `TabHome`, `TabId`, `TabProfile`):**
   - **`BtidCardWidget` (`btid_card_widget.dart`):**
     - Terima parameter opsional `Uint8List? profilePhotoBytes` (atau konversi ke `ConsumerWidget` / baca `localPassportPhotoProvider` di parent `TabId`, `TabHome`, `BtidIssuedScreen`).
     - Pada `_buildFullCard` (kotak 58×58): render `ClipRRect` + `Image.memory(profilePhotoBytes, fit: BoxFit.cover)` bila tersedia; fallback ke `Icons.person_rounded` hanya jika belum ada foto.
     - Pada `_buildMiniCard` (tampil di `TabHome`): tampilkan avatar foto profil berukuran `44×44` dengan border aksen toska bila `profilePhotoBytes != null` (fallback ke ikon shield bila belum ada).
   - **`TabProfile` (`tab_profile.dart`):**
     - Pada `_buildProfileHeader`: ganti kotak avatar 56×56 `Icons.person_rounded` menjadi foto profil chip paspor dari `localPassportPhotoProvider` (dengan badge/tooltip privasi *"Foto Chip Paspor (Terenkripsi Lokal)"* dan aksi tap untuk pratinjau penuh).
     - Perbaiki nilai hardcoded peninggalan prototipe di `TabProfile`: ganti bendera statis `'🇬🇧'` di baris 206 menjadi pemetaan dinamis kode negara `nationality` (mis. `IDN` -> `🇮🇩`, `GBR` -> `🇬🇧`, `AUS` -> `🇦🇺`, `SGP` -> `🇸🇬`, dll.) dan sanitasi keterangan `'VERIFIED VISITOR'` / detail SIM agar konsisten dengan negara asal kredensial aktif.
   - **`TabId` (`tab_id.dart`):**
     - Ganti string hardcoded `'HM Passport Office (UK CSCA Anchor)'` di `_showSecurityDetails` (baris 227) dengan metadata aktual dari `btidCred.passportAuthSummary` (mis. `'IDN · UNVERIFIED_NO_TRUST_ANCHOR (DSC Valid)'` atau nama otoritas CSCA bila sertifikat telah di-drop ke `assets/certs/csca/`).
5. **Sanitasi `AndroidManifest.xml`:**
   - Hapus `android:usesCleartextTraffic="true"` dari [`android/app/src/main/AndroidManifest.xml`](../android/app/src/main/AndroidManifest.xml) utama agar build release mematuhi aturan keamanan jaringan & lolos Check 4 `tools/check_apk_release.sh`.

---

### FASE 5 (Kondisional / Sesuai K-3): Dukungan PACE-GM Bila Diperlukan Paspor Indonesia
**Pemicu:** Hanya dieksekusi apabila pada pengujian fisik L4 (Fase 6) terhadap e-Paspor Indonesia ternyata chip menolak BAC (`6982`) dan memicu `NfcPaceRequired`.
- Implementasikan `PaceCrypto` + `PaceService` untuk mekanisme `id-PACE-ECDH-GM-AES-CBC-CMAC-128` / `256` menggunakan kunci password $\pi = K_{seed}$ dari MRZ, pertukaran `GENERAL AUTHENTICATE` step 1–4, serta `AES Secure Messaging` (`DO'87`/`DO'97`/`DO'8E`).

---

### FASE 6: Pengujian Berjenjang (L0, L1, & L4 Lapangan Paspor Indonesia)
**Target File:**
- [`tools/check_apk_release.sh`](../tools/check_apk_release.sh)
- [`test/fixtures/nfc_fixtures.dart`](../test/fixtures/nfc_fixtures.dart)
- [`test/phase8_nfc_passive_auth_test.dart`](../test/phase8_nfc_passive_auth_test.dart)
- [`test/phase8_nfc_widget_test.dart`](../test/phase8_nfc_widget_test.dart)
- [`docs/work/L4_E2E_TEST_SHEET.md`](work/L4_E2E_TEST_SHEET.md)
- [`docs/work/PROGRESS.md`](work/PROGRESS.md) & [`docs/work/REALITY_GATE_STATUS.md`](work/REALITY_GATE_STATUS.md)

#### 6.1 Uji Statis & Keamanan (Level L0)
1. `bash tools/reality_guard.sh` -> **13/13 PASS** (bebas klaim biometrik palsu, catch kosong, atau literal terlarang).
2. `flutter analyze lib/` -> **0 errors**.
3. Pembaruan heuristik Check 6 di [`tools/check_apk_release.sh`](../tools/check_apk_release.sh#L116-L122): ubah deteksi `"-----BEGIN"` menjadi `"-----BEGIN .*PRIVATE KEY"` (atau kecualikan blok sertifikat publik `-----BEGIN CERTIFICATE-----` di `assets/certs/csca/`) agar drop-in `.pem` CSCA publik tidak memicu false warning, sementara kebocoran kunci privat tetap terdeteksi.
4. `bash tools/check_apk_release.sh build/app/outputs/flutter-apk/app-release.apk` -> **LULUS semua 6 cek** (izin `NFC`, tidak ada `.env`, tidak ada `usesCleartextTraffic=true`, tidak ada private key di `assets/`).
5. Audit grep privasi (R9): pastikan `btid_issuance_service.dart` dan `verification_transaction_service.dart` tidak menyentuh `rawDg2`, `faceImageBytes`, maupun `PassportPhotoStorageService`.

#### 6.2 Uji Unit & Widget Otomatis (Level L1)
1. **Fixtures Baru (`nfc_fixtures.dart`):**
   - `createDg2Binary(...)`: generator `EF.DG2` sintetis valid (Tag `0x75 -> 0x7F61 -> 0x7F60 -> 0x5F2E`, BDB `FAC\0`) berisi byte **JPEG sintetis valid** (non-PII) berukuran kecil maupun multi-chunk (`> 12 KB` dan `> 32 KB` opsional), serta varian JP2 (`00 00 00 0C 6A 50 20 20`) dan varian korup.
   - `createSodBinary(...)` yang ditingkatkan: menghasilkan sertifikat X.509 CSCA + DSC asli dengan pasangan kunci **RSA/ECDSA nyata** dari `pointycastle` dan menandatangani `DER(SET(signedAttrs))` secara kriptografis (menggantikan signature dummy `[1..32]`), serta hash map untuk `{1: dg1, 2: dg2}`.
2. **Skenario Unit Test Baru (`phase8_nfc_passive_auth_test.dart`):**
   - `Dg2Parser`: ekstrak gambar JPEG dari `EF.DG2` Tag `0x5F2E` dan `0x7F2E`, verifikasi lebar/tinggi dan magic bytes.
   - `Dg2Parser`: deteksi akurat header `JP2` (`00 00 00 0C 6A 50 20 20`) dan `J2K` (`FF 4F FF 51`).
   - `Dg2Parser` negatif: tolak `EF.DG2` kosong, tanpa tag `0x5F2E/0x7F2E`, atau tanpa header gambar valid (`ValidationFailure`).
   - `ApduService`: baca file multi-chunk `> 10 KB` dengan `6282` EOF warning pada akhir file dan backoff ukuran chunk saat `6700`.
   - `NfcPassportService`: alur lengkap BAC -> `EF.COM` -> `DG1` -> `DG2` -> `EF.SOD` melalui `MemoryIsoDepTransceiver`, menghasilkan `PassportChipData` dengan `displayableFaceImageBytes` dan `dgHashesMatched == {1: true, 2: true}`.
   - `CscaTrustStore` drop-in loader:
     - Saat folder `assets/certs/csca/` kosong -> `hasTrustAnchor('IDN') == false` -> PA menghasilkan `PassiveAuthStatus.unverifiedNoTrustAnchor`.
     - Saat bundle mock berisi file `.der` dan `.pem` sertifikat publik valid -> otomatis termuat, memverifikasi signature DSC asli secara matematis, dan menghasilkan `PassiveAuthStatus.genuine`.
     - Saat bundle mock berisi `.pem` dengan blok `PRIVATE KEY` -> ditolak oleh loader (`ValidationFailure`).
   - `PassiveAuthService` negatif:
     - Ubah 1 byte pada `DG2` -> `PassiveAuthStatus.hashMismatch` (`dgHashesMatched[2] == false`, `isValid == false`).
     - Rusak tanda tangan kriptografis `EF.SOD` -> `PassiveAuthStatus.signatureInvalid`.
     - Pakai DSC dari negara yang CSCA-nya terdaftar namun ditandatangani kunci lain -> tidak boleh `genuine` (`signatureInvalid`).
   - `PassportPhotoStorageService`: roundtrip simpan -> muat AES-256-GCM menghasilkan byte identik, file di disk tidak mengandung header plaintext JPEG/PNG (`FF D8 FF` / `89 50 4E 47`), dan `deletePhoto()` membersihkan file saat `clearCredential()`.
   - Privasi (R9): uji payload `BtidIssuanceService` tidak mengandung byte foto DG2.
3. **Skenario Widget Test Baru (`phase8_nfc_widget_test.dart`):**
   - `PassiveAuthStepView` menampilkan widget `Image` untuk foto chip `DG2`, dimensi/format, serta lencana `DG1 Hash ✅` dan `DG2 Hash ✅`.
   - `PassiveAuthStepView` menampilkan kartu diagnostik jujur apabila `faceDecodeError != null` (tanpa avatar palsu) dan status jujur `UNVERIFIED_NO_TRUST_ANCHOR` ketika CSCA belum di-drop.
   - `PkiSecurityModal` menampilkan rincian `DG2` dan status PA tanpa overflow.
   - `BtidCardWidget` (full & mini) dan `TabProfile` merender foto profil lokal terenkripsi jika tersedia, dan menampilkan bendera negara dinamis (bukan hardcoded UK) serta metadata PA dinamis di `TabId`.

#### 6.3 Uji Lapangan Fisik End-to-End (Level L4 — Bukti Akhir Keberhasilan)
**Prasyarat:** Minimal 2 HP Android fisik ber-NFC aktif + APK release staging (`flutter build apk --release --dart-define-from-file=env/staging.json`) + minimal 2 buku **e-Paspor fisik Republik Indonesia** (berlogo chip emas di sampul) dengan izin pemilik.

**Prosedur Pengujian `E18` (Pembaruan `docs/work/L4_E2E_TEST_SHEET.md`):**
1. **Uji Positif e-Paspor Indonesia & Persistensi Foto Profil:**
   - Pindai halaman biodata paspor Indonesia di `MrzScannerScreen` (verifikasi nomor paspor 8 karakter + `<`, DOB, Expiry terbaca akurat).
   - Tempelkan belakang HP Android ke area antena chip paspor Indonesia (pada e-Paspor Indonesia umumnya di sampul belakang bagian dalam atau halaman biodata polikarbonat tergantung edisi buku).
   - **Kriteria Lulus Mutlak:**
     - Tahapan progres berjalan berurutan hingga selesai dalam `<= 8 detik`: `BAC -> EF.COM -> DG1 -> DG2 (KB counter) -> EF.SOD -> Passive Auth`.
     - **Layar `PassiveAuthStepView` menampilkan foto wajah pemegang paspor yang IDENTIK dengan foto yang tercetak di buku paspor fisik.**
     - Format gambar (`JPEG` atau `JPEG 2000 -> PNG`), ukuran KB `DG2`, `DG1 Hash ✅`, dan `DG2 Hash ✅` tampil jelas.
     - Modal `Security details` menampilkan sertifikat Document Signer Indonesia asli (bukan dummy/UK hardcoded) serta status CSCA yang jujur (`UNVERIFIED · NO TRUST ANCHOR` bila belum ada file CSCA di `assets/certs/csca/`, atau `VALIDATED · GENUINE` setelah file `.der`/`.pem` CSCA RI dimasukkan).
     - Setelah menyelesaikan onboarding ke dashboard, tutup paksa aplikasi (*kill app*) lalu buka ulang: **foto profil paspor tetap tampil dari enkripsi lokal** pada mini card `TabHome`, kartu `BtidCardWidget` di `TabId`, dan header `TabProfile` (beserta bendera 🇮🇩).
2. **Uji Negatif Fisik (Anti-Fake Pass):**
   - **Uji salah kunci BAC:** Gunakan input manual dengan mengganti 1 digit tanggal lahir/expiry -> wajib gagal `NfcBacFailed`, tidak ada foto tampil.
   - **Uji salah buku (Anti-Clone/Swap):** Scan MRZ paspor A, tempelkan paspor B -> wajib ditolak (`NfcBacFailed` atau `NfcDataMismatch`), tidak ada foto paspor B yang lolos sebagai paspor A.
   - **Uji paspor digeser tengah baca `DG2`:** Angkat HP saat indikator pembacaan `DG2` berjalan ~40% -> wajib melempar `NfcTagLost` dengan tombol `Try Scanning Again`, tanpa foto terpotong/rusak yang dianggap sukses.

---

## 5. RINGKASAN DELIVERABLE & URUTAN EKSEKUSI

| Urutan | Deliverable | Estimasi | Ketergantungan |
| :--- | :--- | :--- | :--- |
| **1** | **Fase 1:** Hardening `ApduService` (chunking adaptif, panjang ASN.1 besar, `6282`, baca `DG2`) & perbaikan `EF.COM`/`DG1` | 1 hari | — |
| **2** | **Fase 2 [`K-2`]:** `Dg2Parser` (TLV + ISO 19794-5) & `PassportImageDecoder` (JPEG + JPEG 2000 OpenJPEG Android) | 1.5 – 2 hari | Fase 1 |
| **3** | **Fase 3 [`K-4`]:** Verifikasi signature RSA/ECDSA nyata di `SodParser` + `PassiveAuthService` & `CscaTrustStore` siap drop-in `assets/certs/csca/` (`.der`/`.pem`) dengan fallback jujur `UNVERIFIED_NO_TRUST_ANCHOR` | 1.5 hari | Fase 1 |
| **4** | **Fase 4 [`K-1`]:** `PassportPhotoStorageService` (AES-256-GCM lokal), UI `PassiveAuthStepView`, foto profil di `BtidCardWidget` (`TabHome`/`TabId`) & `TabProfile`, sanitasi UK hardcode & `AndroidManifest.xml` | 1.5 hari | Fase 1–3 |
| **5** | **Fase 6 (L0 & L1):** Test fixtures JPEG/JP2 + X.509 signature nyata, unit test `CscaTrustStore` drop-in & AES vault, widget test profil, `reality_guard.sh`, dan `check_apk_release.sh` | 1 hari | Fase 1–4 |
| **6** | **Fase 6 (L4 Fisik) & Fase 5 Kondisional [`K-3`]:** Uji langsung di HP Android ber-NFC dengan e-Paspor Indonesia fisik (plus implementasi `PACE-GM` hanya jika chip menolak BAC dengan `NfcPaceRequired`), serta pembaruan `L4_E2E_TEST_SHEET.md` & `PROGRESS.md` | 0.5 – 1 hari (+2 hari jika butuh PACE) | HP fisik + e-Paspor RI |
