# Gemini Review — 2026-12-28 (MJR CloudFlow)

Source: Gemini conversation https://gemini.google.com/app/888858df85fcc5b5
(first attempt refused, retry produced full answer + 4 mockup images;
image URLs were session blob URLs only, not public).
Status: design spec accepted as input; OneDrive draft NOT yet integrated.
Bodhi reviews/fixes before merging. ChatGPT review still pending at save time.

## Mockups (4 images, described by browser)

1. Ringkasan (dark): large title + gear; total-storage card
   (1.4 TB / 3.2 TB, 44%, capsule bar); Akun Terhubung grouped card
   (Drive/MEGA/OneDrive rows, icon + used/total + bar + %; MEGA orange
   bar + "Hampir penuh" pill); Aktivitas Terbaru rows; floating glass
   tab bar (Ringkasan/Transfer/Cloud/Berkas) + floating blue "+".
2. Transfer (light): large title + "+"; segmented Semua/Aktif/Selesai/Gagal;
   Sedang Berjalan rows (file icon, "ke Google Drive", progress bar,
   "Mengunggah • 68% • 4,2 MB/dtk • sisa 12 dtk", pause button;
   paused row with play; failed row red warning + retry); Selesai row
   with green check; floating glass tab bar + "+".
3. Cloud (dark): title + "+ Tambah"; Akun Terhubung rows (provider icon,
   name, email, status pill Terhubung / Terenkripsi E2E with lock,
   storage bar); Server & Protokol rows FTP & SFTP / WebDAV with
   "Segera Hadir" pills; floating glass tab bar.
4. Berkas (light): back "Saya", Edit, "..."; large title "Google Drive",
   grid/sort icons; search field "Cari berkas"; breadcrumb
   Saya > Dokumen > 2026; flat rows 32pt icon + middle-truncated name +
   metadata + "..."; floating glass tab bar.

Note: emails/storage numbers in mockups are invented placeholders.

## Design spec (accepted direction)

- 4 tabs only: Ringkasan (square.grid.2x2), Transfer
  (arrow.up.arrow.down, badge), Cloud (cloud), Berkas (folder).
  Aktivitas via "Lihat Semua"; Pengaturan via gear on Ringkasan;
  Tambah Akun as sheet from Cloud "+".
- Tokens: canvas #F2F2F7/#000000, card #FFFFFF/#1C1C1E,
  elevated #F9F9FB/#2C2C2E, separator #E5E5EA/#38383A,
  accent #2563EB/#3B82F6, text #111827/#F9FAFB,
  secondary #6B7280/#9CA3AF, success #15803D/#22C55E,
  warning #B45309/#F59E0B, error #B91C1C/#EF4444.
  Prefer system colours where they match.
- Type: largeTitle bold; section caption semibold uppercase tracked;
  metric title bold monospacedDigit; filename body medium, 1 line,
  truncation .middle; metadata footnote monospacedDigit.
- Spacing: 16pt screen padding, 16pt continuous corner radius,
  20-24pt section gaps, row padding 12v/16h, hairline dividers.
- Glass (.ultraThinMaterial) ONLY nav bar, floating tab bar, floating
  controls. Content flat solid. Status always icon + Indonesian text,
  never colour alone. Empty/error/offline states specified
  (offline = slim non-blocking banner).
- Honesty note in Transfer: Drive uploads segments sequentially.

## OneDrive draft (Gemini) — review notes before integrating

Sound parts: OAuth Authorization Code + PKCE S256 + state,
login.microsoftonline.com/common (personal + work/school),
scopes openid profile offline_access Files.ReadWrite User.Read,
Keychain token store (AfterFirstUnlockThisDeviceOnly),
createUploadSession, 10 MiB chunks (multiple of 320 KiB),
no Authorization header to pre-authenticated uploadUrl,
nextExpectedRanges resume query, 202 progress / 200-201 complete,
429 Retry-After + 5xx exponential backoff with offset re-query,
conflictBehavior rename, provider protocol sketch.

Fixes Bodhi must apply when integrating:
- Needs a real Microsoft Entra app registration Client ID entered
  in-app by the user (like Google Client ID); redirect URI must be
  registered exactly. Draft uses com.bangmujer.mjrcloudflow://oauth/microsoft;
  verify against Info.plist scheme registration.
- Keychain delete query must not include kSecAttrAccessible
  (may fail to match); delete by class+service+account only.
- Fractional-second ISO8601 dates: custom formatter fallback.
- Filename path encoding: #, %, : in root:/path:/ routing is fragile;
  prefer parent item ID routing when folder known.
- Chunk held as 10 MiB Data in memory: bounded, acceptable, but
  consider slice-file upload like Drive engine for consistency.
- Zero-byte file path in draft is dubious; verify Graph behaviour
  or use simple PUT for tiny files.
- 401 on pre-authenticated uploadUrl means session dead, not token
  refresh; simplify to session-expired + restart-session offer.
- ResumableUploadState contains sensitive uploadUrl: store in
  protected container, never log, delete on complete/cancel.
- Sendable conformances on NSObject subclass may warn/fail under
  strict concurrency; adjust during integration compile.
- Verify on device: personal + work account, kill-app resume,
  locked-device Keychain access, redirect round-trip.
