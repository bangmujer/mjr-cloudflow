# Changelog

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
