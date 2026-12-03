# LAPORAN REKAP KERJA: FASE 3 (PASSIVE AUTHENTICATION KRIPTOGRAFIS NYATA & `CscaTrustStore` DROP-IN `.der`/`.pem`)

**Proyek:** Qrypta & Bali Tourist ID  
**Master Plan:** [`docs/RENCANA_KERJA_VERIFIKASI_CHIP_PASPOR_DG2.md`](../RENCANA_KERJA_VERIFIKASI_CHIP_PASPOR_DG2.md) (Fase 3, K-4)  
**Branch Kerja:** `fix/real-behavior`  
**Tanggal Eksekusi:** 3 Desember 2026  
**Status Fase (L0 Static/CI & L1 Kriptografi X.509 / CMS / Drop-In AssetBundle):** ✅ **LULUS (Tanpa Fake Pass)**  
**Status Trust Anchor RI Nyata & Perangkat Fisik (L4 Hardware):** ⚠️ **BELUM DIUJI / TERTUNDA** *(Sertifikat publik CSCA Direktorat Jenderal Imigrasi RI resmi dan chip e-Paspor RI fisik belum tersedia di lingkungan server headless ini, sehingga default runtime untuk paspor `IDN` secara jujur melaporkan `UNVERIFIED_NO_TRUST_ANCHOR`)*

---

## 1. RINGKASAN EKSEKUTIF

Sebelum Fase 3:
- `CscaTrustStore` berisi 7 entry *placeholder* (`IDN`, `GBR`, `USA`, `AUS`, `DEU`, `SGP`, `UTO`) dengan `thumbprintSha256` dummy dan `rawPublicKey: null`, sehingga verifikasi terhadap negara tersebut menghasilkan status `PassiveAuthStatus.genuine` secara semu tanpa validasi tanda tangan kriptografis apa pun.
- `SodParser` mengasumsikan semua sertifikat `TBSCertificate` memiliki `[0] EXPLICIT version` di indeks 0, tidak mengekstrak `SubjectPublicKeyInfo` (`subjectPublicKey`), tidak menyimpan `rawTbsCertificate` maupun `certSignatureBytes`, tidak mengonversi outer tag `signedAttrs` (`0xA0 -> 0x31` per RFC 5652 §5.4), memakai fallback `DateTime.now()` saat parsing tanggal gagal, serta keliru menangkap `digestAlgorithm` pada `SignerInfo` sebagai `sigAlgoOid` ketika `signedAttrs` mendahului `signatureAlgorithm`.
- `PassiveAuthService` hanya mengecek `parsedSod.signatureBytes.isEmpty` tanpa memverifikasi tanda tangan digital `EF.SOD` dengan kunci publik DSC, dan tidak pernah memverifikasi tanda tangan `CSCA -> DSC`.

Pada Fase 3, seluruh verifikasi Passive Authentication diubah menjadi **verifikasi kriptografis matematis nyata** (RSA PKCS#1 v1.5, RSA-PSS, serta ECDSA NIST & Brainpool) dan **arsitektur drop-in asset CSCA `.der`/`.pem` tanpa menyisipkan sertifikat dummy**:
- Menambahkan helper X.509 & kriptografi bersama ([`x509_crypto_helper.dart`](../../lib/src/features/authentication/data/nfc/x509_crypto_helper.dart)) beserta workaround slicing eksak `ASN1Parser` (`exactDerBytes`) untuk mengatasi bug `_position` pada `pointycastle 3.9.1`.
- Menghapus seluruh entri dummy dari `CscaTrustStore`, mendaftarkan `assets/certs/csca/` pada `pubspec.yaml`, dan membangun loader otomatis `AssetManifest.loadFromAssetBundle(...)` untuk `.der`/`.cer`/`.crt`/`.pem` (multi-cert PEM + penolakan keras `PRIVATE KEY` per Golden Rule R9).
- Menghubungkan `NfcPassportService.readPassport()` ke `verifyPassiveAuthenticationAsync(...)` agar sertifikat drop-in selalu dimuat sebelum validasi rantai trust.

---

## 2. MATRIKS EVALUASI KPI FASE 3 (TANPA FAKE PASS)

| # | KPI Fase 3 (`RENCANA_KERJA_VERIFIKASI_CHIP_PASPOR_DG2.md`) | Level | Hasil Aktual | Bukti & Catatan Jujur |
| :- | :--- | :--- | :--- | :--- |
| **1** | Parsing `TBSCertificate` X.509 v1/v3 (`0xA0` version check), ekstraksi SPKI (RSA & ECDSA NIST/Brainpool), `rawTbsCertificate`, `certSignatureBytes`, konversi `signedAttrs` (`0xA0 -> 0x31`), & hapus fallback `DateTime.now()` | L1 | ✅ **LULUS** | Teruji di `SodParser` + `X509CryptoHelper`: v3 & v1 DSC berhasil diurai, SPKI RSA/NIST P-256/Brainpool P-256r1 diekstrak, waktu tidak valid melempar `ValidationFailure`, bug indeks `SignerInfo` & slicing `ASN1Parser` teratasi dengan `exactDerBytes`. |
| **2** | Verifikasi hash DG1/DG2 termasuk `SHA-224` (`2.16.840.1.101.3.4.2.4`) serta verifikasi tanda tangan nyata `EF.SOD` atas `DER(SET(signedAttrs))` (RSA PKCS#1 v1.5, RSA-PSS, ECDSA) | L1 | ✅ **LULUS** | Teruji matematis dengan keypair RSA-2048 PKCS#1 v1.5, RSA-2048 RSASSA-PSS, ECDSA `secp256r1`, dan ECDSA `brainpoolP256r1` + digest `SHA-224`; modifikasi 1 byte signature terdeteksi sebagai `PassiveAuthStatus.signatureInvalid`. |
| **3** | Verifikasi rantai tanda tangan `CSCA -> DSC`, multi-generasi/rotasi CSCA per negara, penolakan `CSCA` salah key/kedaluwarsa (`signatureInvalid`), & status jujur `UNVERIFIED_NO_TRUST_ANCHOR` | L1 | ✅ **LULUS** | Teruji memverifikasi rantai `CSCA -> DSC`, memilih CSCA aktif di antara multi-sertifikat, menolak key salah & CSCA expired-only sebagai `signatureInvalid`, serta melaporkan `unverifiedNoTrustAnchor` bila trust store kosong. |
| **4** | Eliminasi entri dummy `CscaTrustStore`, registrasi folder `assets/certs/csca/` (`pubspec.yaml`, `.gitkeep`, `README.md`), normalisasi `C=` ISO alpha-2 -> ICAO alpha-3 (`ID -> IDN`), & penolakan `PRIVATE KEY` (R9) | L1 | ✅ **LULUS** | `CscaTrustStore()` + `ensureLoaded()` dimulai kosong (`hasTrustAnchor('IDN') == false`); teruji memuat `.der` + multi-cert `.pem` via `AssetManifest.bin`, menormalkan `C=ID -> IDN`, & melempar `ValidationFailure` untuk `.pem` berisi `PRIVATE KEY`. |
| **5** | Fixture L1 menggunakan tanda tangan kriptografis X.509 & CMS `EF.SOD` nyata (bukan byte nol/dummy) | L1 | ✅ **LULUS** | `NfcTestFixtures.createSodSpecimen` menghasilkan sertifikat self-signed CSCA + DSC X.509 dan tanda tangan CMS `SignedData` riil untuk seluruh spesimen test. |
| **6** | Reality Guard CI (`tools/reality_guard.sh`), Analisis Statik Dart, & Regresi Test Suite (`flutter test`) | L0 / L1 | ✅ **LULUS (272/272)** | `reality_guard.sh` **13/13 HIJAU**; `flutter analyze` 5 file target **0 errors, 0 warnings** (3 `info` pre-existing `depend_on_referenced_packages` untuk `pointycastle`); `flutter test` **272/272 lulus**. |
| **7** | Uji dengan file sertifikat publik **CSCA RI resmi** (`.der`/`.pem` ICAO PKD) & chip **e-Paspor Indonesia fisik** | L4 | ⚠️ **BELUM DIUJI / TERTUNDA** | **Penyebab:** Folder `assets/certs/csca/` belum berisi sertifikat CSCA RI resmi (hanya `.gitkeep` & `README.md`) dan mesin server Linux headless tidak memiliki hardware NFC maupun buku e-Paspor RI fisik. |

---

## 3. RINCIAN PERUBAHAN TEKNIS PER FILE

### 3.1 Helper Kriptografi & Parsing X.509 Bersama
- [`lib/src/features/authentication/data/nfc/x509_crypto_helper.dart`](../../lib/src/features/authentication/data/nfc/x509_crypto_helper.dart) *(Baru)*
  - **`exactDerBytes(ASN1Object)`:** Mengekstrak potongan byte DER eksak menggunakan `obj.totalEncodedByteLength`, mengatasi bug slicing `ASN1Parser._position` di `pointycastle 3.9.1` yang mengikutsertakan elemen ASN.1 berikutnya ke dalam `encodedBytes` untuk child elemen setelah offset > length elemen (berdampak kritis pada `signedAttrs [0]` dan `SPKI`).
  - **`parseX509Certificate` / `parseX509CertificateSequence`:** Mendukung X.509 v1 maupun v3 (`0xA0` explicit version), mengurai `Issuer/Subject DN`, `SubjectPublicKeyInfo`, parameter `RSASSA-PSS`, `signatureBytes`, serta `UTCTime`/`GeneralizedTime` secara ketat (`ValidationFailure` jika format tanggal tidak valid).
  - **`decodePublicKeyFromSpki` & `verifySignature`:** Mendukung kunci RSA (`PKCS#1 v1.5` SHA-1/224/256/384/512 serta `RSASSA-PSS` dengan `ParametersWithSaltConfiguration`) dan kunci ECDSA (`NIST P-256`, `P-384`, `P-521` serta `Brainpool P224r1/P256r1/P320r1/P384r1/P512r1`) dengan decoding signature ASN.1 DER `SEQUENCE { r, s }` maupun IEEE P1363 raw fallback.
  - **`computeDigest` & `normalizeIcaoCountryCode`:** Mendukung digest `SHA-1`, `SHA-224`, `SHA-256`, `SHA-384`, `SHA-512` (menolak OID tak dikenal tanpa fallback diam-diam) dan pemetaan kode negara X.509 alpha-2 ke ICAO alpha-3 (`ID -> IDN`, `SG -> SGP`, dll.).

### 3.2 Parser `EF.SOD` & Trust Store Drop-In
- [`lib/src/features/authentication/data/nfc/sod_parser.dart`](../../lib/src/features/authentication/data/nfc/sod_parser.dart)
  - Menambahkan field `rawTbsCertificate`, `certSignatureBytes`, `signaturePssParams`, dan mengisi `subjectPublicKey` SPKI asli pada `DscCertificate`; serta `signerDigestAlgorithmOid` & `signaturePssParams` pada `ParsedSod`.
  - Memperbaiki parsing `SignerInfo` (memisahkan `siElems[2]` `digestAlgorithm` dari `signatureAlgorithm` di indeks `>= 3`) serta mengonversi tag `signedAttrs` dari `0xA0` ke `0x31` (`SET OF`) secara DER eksak.
  - Mengubah `_extractDscCertificate` agar memakai `X509CryptoHelper.parseX509CertificateSequence` dan menolak `EF.SOD` tanpa sertifikat DSC (`ValidationFailure`).
- [`lib/src/features/authentication/data/nfc/csca_trust_store.dart`](../../lib/src/features/authentication/data/nfc/csca_trust_store.dart)
  - Menghapus seluruh entri dummy (`IDN`, `GBR`, `USA`, `AUS`, `DEU`, `SGP`, `UTO`) dan mengubah penyimpanan internal ke `Map<String, List<CscaCertificate>>` per negara (mendukung multi-generasi/rotasi CSCA).
  - Menambahkan `ensureLoaded()`, `loadFromAssetBundle(...)` berbasis `AssetManifest.loadFromAssetBundle(...)`, `loadFromPemString(...)` (mendukung multi-cert & menolak keras `PRIVATE KEY`), dan `loadFromDerBytes(...)` dengan perhitungan thumbprint SHA-256 asli serta ekstraksi SPKI.
- [`assets/certs/csca/.gitkeep`](../../assets/certs/csca/.gitkeep), [`assets/certs/csca/README.md`](../../assets/certs/csca/README.md), & [`pubspec.yaml`](../../pubspec.yaml)
  - Menyiapkan folder drop-in sertifikat publik CSCA dan mendaftarkan `- assets/certs/csca/` ke `flutter.assets`.

### 3.3 Mesin Passive Authentication & Layanan NFC
- [`lib/src/features/authentication/data/nfc/passive_auth_service.dart`](../../lib/src/features/authentication/data/nfc/passive_auth_service.dart)
  - Menambahkan `verifyPassiveAuthenticationAsync(...)` yang memanggil `_cscaTrustStore.ensureLoaded()` terlebih dahulu.
  - Mengimplementasikan Tahap 4B (verifikasi matematis tanda tangan `EF.SOD` atas `rawSignedAttrs` menggunakan SPKI DSC) dan Tahap 5 (verifikasi matematis `dsc.certSignatureBytes` atas `dsc.rawTbsCertificate` terhadap seluruh kandidat `CscaCertificate` aktif di negara penerbit, atau status jujur `UNVERIFIED_NO_TRUST_ANCHOR` bila belum ada CSCA negara tersebut).
- [`lib/src/features/authentication/data/nfc/nfc_passport_service.dart`](../../lib/src/features/authentication/data/nfc/nfc_passport_service.dart)
  - Memperbarui pemanggilan Tahap 10 dari sinkron menjadi `await _passiveAuthService.verifyPassiveAuthenticationAsync(...)`.

### 3.4 Test Fixtures & Test Suite L1
- [`test/fixtures/nfc_fixtures.dart`](../../test/fixtures/nfc_fixtures.dart)
  - Menambahkan `SodSignatureSpec` (`ecdsaP256Sha256`, `ecdsaBrainpoolP256Sha256`, `rsa2048Pkcs1Sha256`, `rsa2048PssSha256`) dan `NfcTestFixtures.createSodSpecimen(...)` yang menghasilkan CSCA DER, DSC DER, dan `EF.SOD` dengan tanda tangan kriptografis PointyCastle riil (menggunakan cache keypair deterministik per proses agar eksekusi unit test tetap cepat).
- [`test/phase8_nfc_passive_auth_test.dart`](../../test/phase8_nfc_passive_auth_test.dart)
  - Memperbarui unit test Phase 8.2, Fase 1, & Fase 2 agar memakai spesimen berkunci asli & menegaskan perilaku jujur trust store kosong (`unverifiedNoTrustAnchor`).
  - Menambahkan **6 test baru** pada group `'Fase 3: Real Cryptographic Passive Auth & CSCA Drop-In Trust Store (Level L1)'` (total test di file ini naik dari 44 menjadi **50**, ditambah 5 test di `phase8_nfc_widget_test.dart` = **55 test NFC/widget**).

---

## 4. BUKTI VERIFIKASI EKSEKUSI

Seluruh perintah berikut dijalankan **setelah edit kode terakhir**:

1. **Analisis Statik 5 File Target Fase 3:**
   ```bash
   flutter analyze lib/src/features/authentication/data/nfc/x509_crypto_helper.dart lib/src/features/authentication/data/nfc/sod_parser.dart lib/src/features/authentication/data/nfc/csca_trust_store.dart lib/src/features/authentication/data/nfc/passive_auth_service.dart lib/src/features/authentication/data/nfc/nfc_passport_service.dart
   ```
   *Hasil:* `3 issues found. (ran in 0.5s)` — **0 errors, 0 warnings** (hanya 3 `info` `depend_on_referenced_packages` untuk paket `pointycastle` di `sod_parser.dart` dan `x509_crypto_helper.dart`).

2. **Analisis Statik Seluruh `lib/`:**
   ```bash
   flutter analyze lib/
   ```
   *Hasil:* `88 issues found. (ran in 3.5s)` — **0 errors**, **0 warnings baru** (pertambahan +2 dari `86` ke `88` berasal dari 2 directive import `pointycastle` baru di `x509_crypto_helper.dart`).

3. **Reality Guard CI (`tools/reality_guard.sh`):**
   ```bash
   bash tools/reality_guard.sh
   ```
   *Hasil:* Exit code `0` — **13/13 PASS** (`🎉 [REALITY GUARD HIJAU] Seluruh kode mematuhi Golden Rules integritas.`).

4. **Test NFC Phase 8, Fase 1–3 & Widget UI NFC:**
   ```bash
   flutter test test/phase8_nfc_passive_auth_test.dart test/phase8_nfc_widget_test.dart
   ```
   *Hasil:* Exit code `0` — `00:03 +55: All tests passed!` (**55/55 lulus**).

5. **Keseluruhan Test Suite Proyek:**
   ```bash
   flutter test
   ```
   *Hasil:* Exit code `0` — `00:07 +272: All tests passed!` (**272/272 lulus**, bertambah +6 test dari 266 pada Fase 2; 0 failed, 0 skipped).

---

## 5. CATATAN GAP JUJUR & LANGKAH BERIKUTNYA

1. **Gap Terbuka di Fase 3 (Wajib Dicatat Jujur):**
   - **Sertifikat Publik CSCA RI Nyata & E-Paspor RI Fisik (L4):** Folder [`assets/certs/csca/`](../../assets/certs/csca/) sengaja dibiarkan tanpa sertifikat CSCA RI placeholder sampai file resmi `.der`/`.pem` (misal dari ICAO PKD / Master List Imigrasi RI) di-drop ke folder tersebut. Oleh karena itu, interoperabilitas terhadap format sertifikat X.509 spesifik CSCA Imigrasi RI & pembacaan chip paspor RI fisik tetap menunggu verifikasi hardware L4.
2. **Langkah Lanjutan:**
   - Melanjutkan ke **Fase 4** ([`docs/RENCANA_KERJA_VERIFIKASI_CHIP_PASPOR_DG2.md`](../RENCANA_KERJA_VERIFIKASI_CHIP_PASPOR_DG2.md)): membangun penyimpanan lokal terenkripsi **AES-256-GCM** untuk foto wajah hasil bacaan chip `DG2` (`PassportPhotoStorageService`), menyimpannya di device saat onboarding/verifikasi chip, menampilkannya pada kartu/profil `BTID` di aplikasi dengan lencana sumber jujur, dan mematuhi Golden Rule R9 (foto tidak pernah dikirim ke blockchain/server dan dihapus saat `clearCredential()`).
