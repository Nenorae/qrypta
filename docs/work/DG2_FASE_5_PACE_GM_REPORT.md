# LAPORAN REKAP KERJA: MILESTONE / FASE 5 (DUKUNGAN PROTOKOL `PACE-ECDH-GM-AES-CBC-CMAC-128/192/256` & AES SECURE MESSAGING)

**Proyek:** Qrypta & Bali Tourist ID  
**Master Plan:** [`docs/RENCANA_KERJA_VERIFIKASI_CHIP_PASPOR_DG2.md`](../RENCANA_KERJA_VERIFIKASI_CHIP_PASPOR_DG2.md) (Fase 5, Keputusan `K-3`, Golden Rules `R1/R2/R4/R9`)  
**Branch Kerja:** `fix/real-behavior`  
**Tanggal Eksekusi:** 3 Desember 2026  
**Status Fase (L0 Static/CI & L1 Cryptographic/Protocol Suite):** ✅ **LULUS (Tanpa Fake Pass — 290/290 Test Lulus)**  
**Status Pengujian Perangkat Fisik & Chip PACE e-Paspor Nyata (L4 Hardware):** ❌ / ⚠️ **BELUM DIUJI (TERBLOKIR HARDWARE)** *(Tidak tersedia perangkat Android ber-NFC maupun buku e-Paspor RI fisik pada lingkungan server Linux headless ini)*

---

## 1. RINGKASAN EKSEKUTIF

Fase 5 mengimplementasikan dukungan protokol **PACE-ECDH-GM (`Supplemental Access Control`)** dan **AES Secure Messaging** sesuai spesifikasi **ICAO Doc 9303 Part 11** & **BSI TR-03110** (Keputusan arsitektur `K-3`):

Sebelum Fase 5:
- `NfcPassportService` hanya mendukung `BAC` (3DES CBC + ISO 9797-1 Retail MAC). Apabila sebuah chip e-Paspor modern menolak `BAC` dengan status word `6982` (*Security status not satisfied*) dan mewajibkan `PACE`, `NfcPassportService` langsung melempar `NfcPaceRequired` dan menghentikan pembacaan.
- `PaceInfo.parseFromBytes` hanya mengambil OID teratas sebagai teks deskripsi mekanisme tanpa menyimpan raw OID bytes, versi PACE, `parameterId`, maupun daftar seluruh mekanisme di `EF.CardAccess` (`SecurityInfos`).
- `ApduService` (`_wrapSecureMessaging` / `_unwrapSecureMessaging`) serta `BacSessionKeys` hanya mendukung 3DES 8-byte `SSC` dan belum mendukung AES-128/192/256 16-byte `SSC` beserta **AES-CMAC 8-byte**.

Melalui eksekusi Fase 5:
1. **`PaceInfo` (`nfc_passport_models.dart`)** ditingkatkan dengan parser DER BER-TLV `SecurityInfos` (`SET`/`SEQUENCE` -> `OID`, `version`, `parameterId` opsional) untuk seluruh entri `EF.CardAccess` serta pemilih otomatis `preferredMechanism` yang memprioritaskan `id-PACE-ECDH-GM-AES-CBC-CMAC` kekuatan tertinggi (`256 > 192 > 128`).
2. **`PaceCrypto` (`pace_crypto.dart`)** dibangun dengan primitif lengkap: derivasi secret MRZ `SHA-1(MRZ_info)` 20 byte, `KDF(secret, c)` (SHA-1 untuk AES-128, SHA-256 untuk AES-192/256), AES-ECB/CBC, **AES-CMAC murni sesuai RFC 4493 / NIST SP 800-38B**, parameter kurva standar ICAO `parameterId` `8..18` (NIST P-192/224/256/384/521 & Brainpool P-192r1/224r1/256r1/320r1/384r1/512r1), **Generic Mapping** ($\tilde{G} = s \cdot G + H$), ECDH shared secret $x$-coordinate, serta token autentikasi `7F49 { 06(OID), 86(PK) }`.
   - *Catatan teknis penting:* Pada uji awal, `CMac(AESEngine(), 128)` bawaan `pointycastle` melempar pengecualian inisialisasi IV saat dipanggil pada aliran APDU/Step 4; implementasi diganti dengan AES-CMAC murni langsung di atas `AESEngine` mengikuti RFC 4493 dan diverifikasi terhadap vektor uji resmi RFC 4493.
3. **`PaceService` (`pace_service.dart`)** mengeksekusi handshake penuh: `MSE:Set AT` (`00 22 C1 A4`) -> `GENERAL AUTHENTICATE` (`INS 0x86`) Step 1 (dekripsi nonce $s$), Step 2 (*Generic Mapping*), Step 3 (*Ephemeral ECDH*), dan Step 4 (verifikasi mutual token `T_IFD` & `T_ICC` constant-time dengan perlindungan anti-refleksi), menghasilkan `BacSessionKeys` ber-`SSC` 16 byte.
4. **`ApduService` & `BacSessionKeys`** kini mendukung mode dual-cipher (`SmCipherAlgorithm.des3`, `aes128`, `aes192`, `aes256`), `IV = AES_ECB(KSenc, SSC)`, padding blok header & data 16-byte pada AES SM, autentikasi tag 8-byte AES-CMAC, `selectPassportApplication` di dalam saluran terenkripsi setelah PACE, serta penanganan `62 82` / `6C xx` pada pembacaan `EF.CardAccess`.
5. **`NfcPassportService`** menjaga alur default **BAC-first (`K-3`)** dengan upgrade otomatis ke `PACE-ECDH-GM` bila chip menolak BAC (`NfcApduException`/`NfcBacFailed`) dan menyediakan opsi `preferPace: true` untuk pengujian/profil PACE langsung.

---

## 2. MATRIKS EVALUASI KPI FASE 5 (JUJUR / TANPA FAKE PASS)

| # | KPI Fase 5 (`RENCANA_KERJA_VERIFIKASI_CHIP_PASPOR_DG2.md`) | Level | Status | Bukti & Catatan Jujur |
| :- | :--- | :--- | :--- | :--- |
| **1** | Parsing `EF.CardAccess` (`SecurityInfos` ASN.1 BER-TLV) dengan pemilihan mekanisme & `parameterId` | L1 | ✅ **LULUS** | `PaceInfo.parseFromBytes` mem-parse `SET OF SEQUENCE` multi-entri, mengekstrak `protocolOid`, `rawOidBytes`, `version`, `parameterId`, dan `preferredMechanism` memilih AES-256 di atas AES-128. Teruji pada unit test `PaceInfo.parseFromBytes`. Kompatibilitas mundur error `NfcPaceRequired` untuk `parameterId=1` tetap utuh. |
| **2** | Primitif Kriptografi `PaceCrypto`: MRZ `SHA-1` + `KDF`, **AES-CMAC (RFC 4493)**, **ECDH Generic Mapping** ($\tilde{G} = s \cdot G + H$), kurva `parameterId` 8–18, & Auth Token `7F49` | L1 | ✅ **LULUS** | Teruji terhadap vektor uji resmi **RFC 4493 AES-128-CMAC** (panjang pesan `0`, `16`, `40`, `64` byte dengan key `2b7e151628aed2a6abf7158809cf4f3c`) serta pertukaran kunci P-256 (`parameterId=12`) dan Brainpool P-384r1 (`parameterId=16`). |
| **3** | Protokol `PaceService` (`MSE:Set AT` `00 22 C1 A4` + `GENERAL AUTHENTICATE` Step 1–4 `INS 0x86`) & deteksi penolakan/pantulan | L1 | ✅ **LULUS** | Teruji end-to-end dengan simulator chip `eMRTD` PACE-GM di memori untuk AES-128 & AES-256; penolakan jujur `NfcBacFailed` saat MRZ salah maupun ketika chip palsu mengembalikan `T_ICC` korup, serta deteksi pantulan kunci publik `PK_Map_ICC == PK_Map_IFD` / `PK_ICC == PK_IFD`. |
| **4** | `AES Secure Messaging` (`DO'87`/`DO'97`/`DO'8E`, 16-byte `SSC`, `IV = E(KSenc, SSC)`, AES-CMAC 8-byte) & integrasi `NfcPassportService` (BAC -> PACE fallback) | L1 | ✅ **LULUS** | Teruji roundtrip bungkus/buka APDU & respons AES-128/AES-256 Secure Messaging, deteksi tamper 1 bit tag MAC -> `NfcApduException`, serta alur penuh `NfcPassportService`: BAC gagal `6982` -> baca `EF.CardAccess` -> PACE-GM -> `SELECT AID` terenkripsi -> `EF.COM` -> `DG1` -> `DG2` (14KB) -> `EF.SOD` -> Passive Auth `genuine`. |
| **5** | Reality Guard CI (`tools/reality_guard.sh`), Analisis Statik Dart (`flutter analyze`), & Regresi Penuh (`flutter test`) | L0 / L1 | ✅ **LULUS (290/290)** | `reality_guard.sh` **13/13 HIJAU**; `flutter analyze` pada 6 file Fase 5 = **0 error, 0 warning** (4 `info` `depend_on_referenced_packages` pra-existing untuk `pointycastle`); `flutter analyze --no-fatal-warnings --no-fatal-infos lib/` = **0 error**; `flutter test` = **290/290 lulus** (`+5` test baru Fase 5). |
| **6** | Uji lapangan perangkat Android ber-NFC + e-Paspor RI/asing fisik yang mewajibkan `PACE` (`6982` pada BAC) | L4 | ❌ / ⚠️ **BELUM DIUJI (TERBLOKIR HARDWARE)** | **Penyebab:** Lingkungan eksekusi adalah server Linux headless tanpa perangkat Android ber-NFC dan tanpa paspor fisik ber-PACE. Sesuai ketentuan anti-fake-pass, verifikasi L4 fisik dicatat belum diuji hingga tersedia perangkat & paspor nyata. |

---

## 3. RINCIAN PERUBAHAN TEKNIS PER FILE

### 3.1 Model & Parser `EF.CardAccess`
1. [`lib/src/features/authentication/domain/models/nfc_passport_models.dart`](../../lib/src/features/authentication/domain/models/nfc_passport_models.dart)
   - Menambahkan model `PaceMechanism` (`protocolOid`, `rawOidBytes`, `version`, `parameterId`, `protocolDescription`, `isSupportedEcdhGmAes`) serta perluasan field pada `PaceInfo` (`protocolOid`, `rawOidBytes`, `version`, `parameterId`, `allMechanisms`, `preferredMechanism`, `isSupportedEcdhGmAes`).
   - Mengimplementasikan parser BER-TLV ASN.1 langsung (`_parseSecurityInfosAsn1`, `_readSingleTlv`, `_decodeOidBytes`, `_decodeUnsignedInt`) untuk mem-parse `SET OF SEQUENCE` di `EF.CardAccess` tanpa ketergantungan rapuh pada struktur internal `ASN1Set` PointyCastle.
   - Memprioritaskan mekanisme PACE-ECDH-GM yang didukung dengan urutan preferensi `AES-256 > AES-192 > AES-128`.

### 3.2 Kriptografi PACE & Layanan Handshake
2. [`lib/src/features/authentication/data/nfc/pace_crypto.dart`](../../lib/src/features/authentication/data/nfc/pace_crypto.dart) *(Baru — 417 baris)*
   - Mendefinisikan konstanta OID `oidPaceEcdhGmAes128`, `oidPaceEcdhGmAes192`, `oidPaceEcdhGmAes256` serta referensi kata sandi `passwordRefMrz` (`0x01`) dan `passwordRefCan` (`0x02`).
   - `deriveMrzPasswordSecret(...)`: menghitung `SHA-1(MRZ_information)` (20 byte) dari `BacCrypto.buildMrzInformation`.
   - `deriveAesKey(...)`: `KDF(secret, counter)` untuk `counter=1` (`KSenc`), `2` (`KSmac`), `3` (`K_pi`) dengan `SHA-1` (AES-128) dan `SHA-256` (AES-192/256).
   - `aesEcbEncryptBlock`, `aesCbcEncrypt`, `aesCbcDecrypt`: operasi blok AES tanpa padding otomatis.
   - `aesCmac` + `_cmacLeftShiftXorRb`: implementasi RFC 4493 AES-CMAC murni berbasis `AESEngine` dengan pemotongan tag default 8 byte (atau 16 byte penuh).
   - `domainParametersForId(int parameterId, {String? protocolLabel})`: kurva standar ICAO `parameterId` `8..18` dengan pelemparan `NfcPaceRequired` terlabel protokol apabila `parameterId` tidak didukung.
   - `generateRandomScalar`, `encodeEcPoint`, `decodeEcPoint`, `computeGenericMappingDomain` ($\tilde{G} = s \cdot G + H$), `computeEcdhSharedSecretX`, `buildAuthTokenInput`, dan `computeAuthToken`.
3. [`lib/src/features/authentication/data/nfc/pace_service.dart`](../../lib/src/features/authentication/data/nfc/pace_service.dart) *(Baru — 297 baris)*
   - `PaceService.establishPaceChannel(...)`:
     - Memvalidasi dukungan mekanisme & `parameterId` (`NfcPaceRequired` bila tidak didukung).
     - Mengirim `MSE:Set AT` (`00 22 C1 A4`) membawa `Tag 80` (OID), `Tag 83` (`0x01` MRZ), dan `Tag 84` (`parameterId`).
     - Mengirim rangkaian `GENERAL AUTHENTICATE` (`CLA=0x10` chaining pada Step 1–3, `CLA=0x00` pada Step 4, `INS=0x86`):
       - Step 1: meminta encrypted nonce `Tag 80`, mendekripsi dengan `K_pi` dan IV nol 16 byte.
       - Step 2: mengirim `Tag 81` ($PK_{Map,IFD}$), menerima `Tag 82` ($PK_{Map,ICC}$), memeriksa anti-refleksi, lalu membentuk domain termapping $\tilde{G}$.
       - Step 3: mengirim `Tag 83` ($PK_{IFD}$), menerima `Tag 84` ($PK_{ICC}$), memeriksa anti-refleksi, menghitung shared secret ECDH $K$ dan menurunkan `KSenc` / `KSmac`.
       - Step 4: menghitung & mengirim `Tag 85` ($T_{IFD}$), memverifikasi `Tag 86` ($T_{ICC}$) secara *constant-time*; mismatch atau penolakan chip pada Step 4 melempar `NfcBacFailed`.

### 3.3 Secure Messaging & Integrasi Alur NFC
4. [`lib/src/features/authentication/data/nfc/bac_crypto.dart`](../../lib/src/features/authentication/data/nfc/bac_crypto.dart)
   - Menambahkan `enum SmCipherAlgorithm { des3, aes128, aes192, aes256 }` dan field `cipherAlgorithm` pada `BacSessionKeys`.
   - Menggeneralisasi `BacCrypto.incrementSsc` agar bekerja untuk panjang `SSC` 8 byte (3DES BAC) maupun 16 byte (AES PACE), serta mengekstrak helper `buildMrzInformation`.
5. [`lib/src/features/authentication/data/nfc/apdu_service.dart`](../../lib/src/features/authentication/data/nfc/apdu_service.dart)
   - Memperbarui `detectPaceSupport` agar menangani status `62 82` (EOF wajar) serta `6C xx` (*Wrong Le*) saat membaca `EF.CardAccess`.
   - Menambahkan parameter opsional `[BacSessionKeys? sessionKeys]` pada `selectPassportApplication` agar `SELECT eMRTD AID` setelah PACE berjalan melalui AES Secure Messaging.
   - Memperluas `_wrapSecureMessaging` dan `_unwrapSecureMessaging` dengan cabang penuh untuk 3DES maupun AES-128/192/256 (`blockSize = 16`, `IV = PaceCrypto.aesEcbEncryptBlock(ksEnc, ssc)`, padding ISO/IEC 7816-4 kelipatan 16 byte, MAC input ter-pad 16 byte, dan verifikasi 8-byte `PaceCrypto.aesCmac`).
6. [`lib/src/features/authentication/data/nfc/nfc_passport_service.dart`](../../lib/src/features/authentication/data/nfc/nfc_passport_service.dart)
   - Menyuntikkan `PaceService` opsional (`PaceService? paceService`) dan opsi `bool preferPace = false`.
   - Menambahkan `_establishSecureChannel`, `_runBacChannel`, dan `_runPaceChannel`: alur default menjalankan BAC terlebih dahulu (`K-3`); jika chip menolak BAC (`NfcApduException` / `NfcBacFailed`), terminal membaca `EF.CardAccess` via `detectPaceSupport`, menegosiasikan `PACE-ECDH-GM`, lalu memilih `eMRTD Application` di dalam saluran Secure Messaging terenkripsi sebelum membaca `EF.COM`, `DG1`, `DG2`, dan `EF.SOD`.

### 3.4 Pengujian Unit & End-to-End Fase 5
7. [`test/phase8_nfc_passive_auth_test.dart`](../../test/phase8_nfc_passive_auth_test.dart)
   - Menambahkan 5 skenario uji komprehensif pada grup `'Fase 5: PACE-ECDH-GM-AES-CBC-CMAC-128/256 & AES Secure Messaging (Level L1)'`:
     1. Verifikasi `PaceCrypto.aesCmac` terhadap 4 vektor uji resmi **RFC 4493**.
     2. Verifikasi `PaceInfo.parseFromBytes` membaca `SecurityInfos SET OF SEQUENCE` multi-entri dan memprioritaskan `ECDH-GM-AES-256`.
     3. Verifikasi `ApduService` roundtrip AES-128 & AES-256 Secure Messaging (dengan & tanpa data/Le) serta penolakan 1-bit MAC tampering.
     4. Uji end-to-end `NfcPassportService`: BAC ditolak (`6982`) -> upgrade otomatis ke `PACE-ECDH-GM-AES-128` (NIST P-256 `parameterId=12`) & `PACE-ECDH-GM-AES-256` (Brainpool P-384r1 `parameterId=16`) -> membaca `DG1` + 14KB `DG2` + `EF.SOD` -> Passive Auth `genuine`.
     5. Uji negatif PACE: penolakan kata sandi MRZ salah & `T_ICC` korup dengan `NfcBacFailed`.

---

## 4. LOG VERIFIKASI AKHIR (DIEKSEKUSI SETELAH EDIT TERAKHIR)

| Pemeriksaan | Perintah | Hasil Teramati |
| :--- | :--- | :--- |
| **Reality Guard (L0)** | `bash tools/reality_guard.sh` | **Exit code `0` — 13/13 `[PASS]`** (`[REALITY GUARD HIJAU]`) |
| **Analisis Statik File Fase 5 (L0)** | `flutter analyze lib/src/features/authentication/data/nfc/pace_crypto.dart lib/src/features/authentication/data/nfc/pace_service.dart lib/src/features/authentication/data/nfc/apdu_service.dart lib/src/features/authentication/data/nfc/bac_crypto.dart lib/src/features/authentication/data/nfc/nfc_passport_service.dart lib/src/features/authentication/domain/models/nfc_passport_models.dart` | **0 error, 0 warning**; `4` lint `info` pra-existing `depend_on_referenced_packages` untuk import `pointycastle` (`bac_crypto.dart` baris 7–9 & `pace_crypto.dart` baris 7) |
| **Analisis Statik Seluruh `lib/` (L0)** | `flutter analyze --no-fatal-warnings --no-fatal-infos lib/` | **Exit code `0` — 0 error** (`87` warning/info terakumulasi di file lintas repo) |
| **Suite Uji NFC & Passive Auth (L1)** | `flutter test test/phase8_nfc_passive_auth_test.dart` | **Exit code `0` — `60/60` test lulus** (`+5` test Fase 5) |
| **Suite Uji Lengkap Proyek (L1)** | `flutter test` | **Exit code `0` — `290/290` test lulus** (termasuk seluruh test Fase 1–5 dan `phase8_nfc_widget_test.dart`) |
| **Uji Lapangan Hardware PACE (L4)** | *Tidak dapat dijalankan di server Linux headless* | ⚠️ **BELUM DIUJI (TERBLOKIR HARDWARE)** — Memerlukan HP Android ber-NFC + e-Paspor fisik ber-PACE |

---

## 5. LANGKAH SELANJUTNYA (FASE 6 — PENGUJIAN L4 LAPANGAN & PENYELESAIAN)

1. Menjalankan uji lapangan fisik (`L4`) pada HP Android ber-NFC dengan buku e-Paspor Republik Indonesia fisik (dan bila tersedia, paspor ber-PACE untuk memverifikasi jalur fallback `BAC 6982 -> PACE-ECDH-GM` pada chip nyata).
2. Memperbarui catatan bukti L4 di `docs/work/L4_E2E_TEST_SHEET.md`, `docs/work/PROGRESS.md`, dan `docs/work/REALITY_GATE_STATUS.md` sesuai hasil uji fisik nyata.
3. Menyinkronkan perubahan heuristik `tools/check_apk_release.sh` (Check 6 untuk sertifikat CSCA `.pem` publik vs `PRIVATE KEY`) pada eksekusi Fase 6 L0/build akhir.
