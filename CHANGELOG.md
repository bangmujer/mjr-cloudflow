# Changelog

## [1.1.1] — 2026-12-28

- Login Google satu tap: OAuth Client ID iOS bawaan ditanam
  (project Google Cloud "MJR CloudFlow", Drive API aktif, consent
  External/Testing, scope `drive.file`). Client ID iOS adalah
  identifier publik, bukan rahasia; tetap bisa diganti di Pengaturan.
- Belum diuji di perangkat: login web + upload file kecil berikutnya.

## [1.1.0] — 2026-12-28

- Shell 5 tab gaya review ChatGPT: Ringkasan, Transfer, Drive, File,
  Pengaturan. Kaca hanya di chrome navigasi, konten rata berkelompok,
  status selalu ikon + teks, nama file terpotong tengah, email
  disamarkan di Ringkasan.
- Alur upload Google Drive tidak berubah, sekarang di tab Transfer.
- MEGA ditandai "Prototipe SDK" dan OneDrive "Segera" — belum
  terhubung, tidak ada data palsu. Penjelajah file belum tersedia.
- Desain hasil konsultasi Gemini + ChatGPT 2026-12-28
  (`docs/GEMINI_REVIEW_2026-12-28.md`,
  `docs/CHATGPT_REVIEW_2026-12-28.md`); jalur dipilih pemilik:
  5 tab, MEGA lewat SDK resmi dulu (lisensi BSD-2-Clause).
- Belum diuji di perangkat.

## [1.0.0] — 2026-12-10

- Rilis pertama.
- Upload resumable Google Drive: 1–60 segmen (chunk berurutan,
  kelipatan 256 KB), jeda/lanjutkan per chunk, checkpoint antar
  peluncuran, retry + backoff, refresh token otomatis.
- Foreground: sesi foreground, layar dijaga menyala, masa tenggang
  background task singkat.
- Live Activity: Dynamic Island + Lock Screen (progres, kecepatan,
  ETA, segmen).
- Login OAuth PKCE (Client ID iOS) atau tempel access/refresh token
  (Keychain).
- Logo: segitiga gaya Drive + panah upload (ikon digambar dari kode
  di `tools/make_app_icon.py`, konsep AI terlampir di chat).
- Belum diuji di perangkat: butuh login Google + file besar di iPhone.
