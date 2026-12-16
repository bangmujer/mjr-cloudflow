# MJR CloudFlow (iOS, Swift)

Upload file besar (mis. 6 GB) ke Google Drive dari iPhone, dengan
resumable upload yang bisa dijeda dan dilanjutkan per segmen, sesi
foreground, dan Live Activity (Dynamic Island + Lock Screen).

Dibangun tanpa Mac: XcodeGen + GitHub Actions, IPA unsigned (TrollStore /
AltStore / Sideloadly), pola yang sama seperti MJR Browser.

## Yang penting diketahui dulu (jujur)

Google Drive API **tidak** punya multipart paralel seperti S3. Satu file
di-upload lewat **satu sesi resumable**: chunk dikirim **berurutan**
dengan header `Content-Range`, server menjawab `308` + header `Range`
untuk byte yang sudah diterima, dan chunk perantara **harus kelipatan
256 KB** (dokumen resmi: "Upload file data", Google Drive API).

Jadi "60 segmen" di app ini = file dibagi 1–60 chunk berurutan, bukan
60 koneksi bersamaan. 60 PUT paralel ke satu sesi yang sama akan
ditolak / tidak terkonfirmasi server. Yang benar-benar mempercepat:

- chunk besar (6 GB / 60 segmen = ±100 MB per chunk),
- tidak mengulang dari nol saat putus — lanjut dari byte terakhir
  yang dikonfirmasi server, per chunk,
- sesi foreground (URLSession foreground + layar dijaga menyala),
  bukan background session yang dibatasi iOS.

Kalau jaringan sering putus, pakai segmen lebih banyak: chunk yang
harus diulang saat gagal jadi lebih kecil. Sesi resumable berlaku
1 minggu; checkpoint (sesi + byte + bookmark file) disimpan di
Application Support, jadi resume tetap bisa setelah app ditutup.

Batas Drive: 1 file sampai 5 TB; upload harian 750 GB per akun.

## Cara pakai

1. Install IPA, buka app → Pengaturan.
2. Login Google (OAuth PKCE) **atau** tempel access token.
   - OAuth: buat Client ID tipe **iOS** di Google Cloud Console →
     APIs & Services → Credentials. Masukkan Client ID di Pengaturan,
     lalu "Login dengan Google". Scope-nya `drive.file` (hanya file
     yang dibuat app ini). Refresh token disimpan di Keychain;
     access token diperbarui otomatis.
   - Tempel token: ambil dari Google OAuth Playground (scope
     `drive.file`), tempel di Pengaturan. Token disimpan di Keychain
     dan hanya dikirim ke `googleapis.com`. Jangan kirim token lewat
     chat / screenshot.
   - "Uji koneksi Drive" menampilkan email + kuota terpakai.
3. Pilih File… dari Files. File dibaca per chunk lewat file slice
   sementara di `tmp` — tidak pernah dimuat utuh ke memori.
4. Atur segmen (1–60), nama di Drive, dan ID folder (opsional).
5. Tekan Upload. **Biarkan app terbuka di depan** selama upload.
   Live Activity menampilkan progres di Dynamic Island / Lock Screen.
   Jeda kapan saja; Lanjutkan memakai sesi yang sama. Batal menghapus
   sesi (mulai dari awal kalau di-upload lagi).

## Build

```sh
python3 tools/make_app_icon.py   # ikon digambar dari kode (tanpa biner di repo)
xcodegen generate
# lalu build Release unsigned di GitHub Actions (.github/workflows/build-ipa.yml)
```

Target: iOS 16.0 (Live Activity: 16.1). Swift 5.10. Tanpa dependensi
pihak ketiga.

## File

- `Sources/DriveAuth.swift` — OAuth PKCE + refresh + Keychain.
- `Sources/UploadStore.swift` — mesin resumable: sesi, status query,
  chunk berurutan, retry + backoff, checkpoint.
- `Sources/UploadLiveActivityCenter.swift` + `LiveActivity/` —
  atribut + widget Live Activity.
- `Sources/ContentView.swift`, `Sources/SettingsView.swift`,
  `Sources/DriveLogoView.swift` — UI.
- `tools/make_app_icon.py` — ikon (segitiga Drive + panah upload).

## Belum ada / batas

- Tidak ada upload latar belakang penuh: iOS menghentikan upload
  foreground saat app di-background lama. Yang ada hanya masa tenggang
  background task singkat + resume.
- Tidak ada mode "pecah jadi 60 file bagian": Drive tidak bisa
  menggabungkannya kembali menjadi 1 file.
- Tidak ada pilihan akun / folder picker Drive: folder diisi manual
  dengan ID folder.
