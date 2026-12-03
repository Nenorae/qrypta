# CSCA Trust Anchors Drop-In Directory

Direktori ini memuat sertifikat publik **CSCA (Country Signing Certification Authority)** resmi untuk verifikasi rantai kriptografis **Passive Authentication (ICAO Doc 9303 Part 10)** pada chip e-Paspor.

## Cara Menambahkan Sertifikat CSCA RI (Tanpa Ubah Kode)

1. Salin file sertifikat publik CSCA Direktorat Jenderal Imigrasi RI (atau negara lain) yang diperoleh secara resmi dari **ICAO PKD / Master List** ke folder ini.
2. Format file yang didukung secara otomatis saat startup/pemindaian NFC:
   - Binary X.509 DER: `.der`, `.cer`, `.crt`
   - Privacy Enhanced Mail: `.pem` (mendukung satu sertifikat atau *multi-certificate bundle* `-----BEGIN CERTIFICATE-----`)
3. Rebuild aplikasi (`flutter run` / `flutter build apk`). `CscaTrustStore.loadFromAssetBundle()` akan membaca seluruh sertifikat di folder ini secara otomatis.

## Batasan Keamanan Wajib (Golden Rule R9)

- **HANYA** simpan sertifikat publik (X.509 `CERTIFICATE`).
- **DILARANG KERAS** meletakkan private key (`PRIVATE KEY`) di folder asset aplikasi; `CscaTrustStore` akan menolak keras (`ValidationFailure`) file `.pem` yang memuat blok private key.
- Apabila folder ini kosong / belum memiliki CSCA untuk negara paspor yang dipindai, aplikasi secara jujur melaporkan status `UNVERIFIED_NO_TRUST_ANCHOR` tanpa memalsukan status terverifikasi.
