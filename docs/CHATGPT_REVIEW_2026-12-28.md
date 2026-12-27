# ChatGPT Review — 2026-12-28 (MJR CloudFlow)

Source: ChatGPT conversation https://chatgpt.com/c/6b319b70-63a8-83e8-bcc9-14804fc0e1d7
(guest conversation was lost after login; prompt resent after Google
sign-in on the free plan; answer scrolled to bottom and read in full).
One combined 2x2 mockup image (session blob URL only, not public).
Status: review input; merged design decision pending user pick.

## Mockup image (1 combined, light UI, 2x2)

Four iPhones, Dynamic Island, 9.41, white UI, blue accent,
5-item tab bar: Ringkasan, Transfer, Drive, File, Pengaturan
(active tab blue on pale-blue pill).
- Overview: "Selamat pagi / CloudFlow", bell; pale-blue total card
  "128 GB digunakan, 1,5 TB total"; Akun Cloud Anda rows
  Drive/MEGA/OneDrive with email, thin blue storage bar, chevron;
  "Transfer aktif" row.
- Transfer: filter chips Semua/Berjalan/Dijeda/Gagal; rows with
  progress, speed/ETA, pause/play/retry; failed row pink "Gagal"
  badge + "Koneksi terputus" + "Coba lagi".
- Cloud Drives: "3 akun terhubung", blue +; account rows with
  green dot + "Terhubung"; "FTP & Server" row.
- File: sort/grid icons, breadcrumb Semua file / Google Drive,
  search, file rows with type icons, size/date, chevron,
  one-line truncated names.
Emails/numbers are placeholders. ChatGPT warns: mask email by
default on dashboard.

## Design spec (summary)

- 5 tabs: Ringkasan, Transfer, Drive, File, Pengaturan.
  Aktivitas from Ringkasan/Pengaturan; FTP & Server inside Drive.
- Concept "tenang, padat, dapat dipercaya": answer in <3s which
  accounts, space left, running transfers, failures/next action.
- Tokens: bg #F2F4F7/#0B0D10, grouped #FFFFFF/#171A1F,
  elevated #FFFFFF/#1E2229, text #111318/#F5F7FA,
  secondary #626B78/#A7B0BC, separator #E3E7ED/#2A3038,
  accent #1677FF/#4D9FFF, accentSoft #EAF3FF/#142B47,
  success #168A4A/#43C57A, warning #B7791F/#F0B64A,
  danger #D92D20/#FF6B61, track #E6EAF0/#2B323C.
  Provider colour only on icon/logo (MEGA #D9272E, OneDrive
  #28A8EA); never colour whole cards per provider.
- Type: SF Pro Dynamic Type; large title 34 bold; section 17
  semibold; row title 16 medium; subtitle 13-14; metadata 12-13;
  big numbers 22-28 semibold; % monospaced digit. No custom font v1.
- Spacing: 4pt grid, 16pt margins, 24pt section gaps, account row
  68-76, file row 60-68, transfer row 84-104, group radius 18-22,
  storage bar 5pt, progress 6pt, touch target >=44.
- Components: AccountRow (GB/TB text, not big %), StorageBar
  (warning >85%, danger >95%, with text), TransferRow (one primary
  action), StatusPill (icon+text), FileRow, EmptyState, ErrorBanner
  (inline, not modal).
- Screens: Ringkasan (total, max 3 accounts, 1 active transfer,
  quick actions, max 3 activity), Transfer (chips, order running >
  waiting > paused > failed > done; swipe actions; detail with
  segments; honest Drive sequential note), Drive (account detail,
  MEGA E2E text not just lock, FTP list), File (breadcrumb, search
  scope folder/account/all, MEGA preview = local decrypt only),
  FTP/SFTP (host-key fingerprint confirm, plain-FTP warning),
  Aktivitas (human log, clearable), Pengaturan (Umum/Transfer/
  Keamanan/Penyimpanan lokal/Tentang; honest TrollStore limits).
- States: no account / no transfer / empty folder / offline banner
  keeping cached lists / token expired re-login / quota full /
  file too large / permission denied, all with next action.
- Accessibility: Indonesian labels, progress accessibility value
  with speed/ETA, Dynamic Type max, WCAG AA, Reduce Motion,
  glass must not hurt contrast.
- Avoid: bordered cards everywhere, big gradients, provider-coloured
  surfaces, 3D icons, heavy shadows, full emails everywhere, raw
  HTTP errors as main message, unclear Upload button, claiming E2E
  or parallel upload or perfect resume when not true.

## MEGA review (summary)

- Verdict: hand-rolled MEGA is a serious crypto/protocol project.
  Prefer official MEGA SDK if licence + iOS integration allow;
  hand-roll only with test vectors, parser fuzzing, security audit,
  long-term protocol maintenance. Licence must be verified from
  official repo (not assumed free for TrollStore distribution).
- Must-get-right: email normalisation; account-type-dependent key
  derivation (legacy AES-based vs newer scheme — exact params from
  official SDK/docs, not blogs); master key unwrapping; never store
  password/derived password key; session vs master key vs RSA key
  separation; per-account Keychain namespace; encrypted node names/
  attributes; per-folder and per-file keys; CSPRNG file key;
  AES-CTR nonce uniqueness + counter across chunks; per-chunk MAC
  and final MAC combination; file-key wrapping with correct key;
  upload URL/token, chunk order/size, completion handle, node
  creation only after complete+valid; safe resume state (no plaintext
  file key in UserDefaults/plain files); multi-account isolation.
- Most dangerous failures look successful: node appears but official
  client cannot open it / MAC invalid on download.
- Proof gate before shipping: old+new test accounts, root listing,
  folder create, 0-byte/1-byte/chunk-boundary/+1/large uploads,
  download SHA-256 match, file uploaded by app opens in official
  MEGA client AND official-uploaded file downloads in app with
  identical hash, Unicode names, nested folders, duplicates,
  network kill, app kill, resume/restart, expired session, wrong
  password, full quota, deleted target folder, two accounts,
  logout wipes local material, upgrade keeps Keychain.
  Unit vectors: AES, CTR counter, chunk MAC sizes, final MAC,
  key wrap/unwrap, attribute crypto, corrupt node parsing,
  nonce non-reuse, SecRandomCopyBytes.
- OneDrive pitfalls: Microsoft identity/scopes/conditional access,
  drive/item/path non-equivalence, personal vs business/SharePoint,
  upload-session chunk/expiry rules, conflict behaviour, delta vs
  Drive changes, throttling Retry-After, sharing/metadata/quota
  differences, Graph error mapping. Use capability model
  (resumable, parallel, delta, sharing, server preview, E2E,
  max size, chunk rules); UI reads capabilities, not provider name.
- Suggested order: account/transfer/capability refactor -> UI with
  mock data -> Drive as reference -> MEGA SDK prototype branch ->
  round-trip proof -> OneDrive Graph -> FTP/SFTP -> defer rest.
  "UI can be fixed; a user's corrupted file cannot."

## Gemini vs ChatGPT — merged read (Bodhi)

Agree: glass nav only, flat grouped content, one blue accent,
status icon+text, middle truncation, monospaced digits, honest
Drive sequential, empty/error/offline states, MEGA E2E labelled.
Differ: Gemini 4 tabs (Pengaturan via gear, floating tab bar + FAB,
mixed dark/light mockups, segmented filter) vs ChatGPT 5 tabs
(Pengaturan tab, standard tab bar, all-light mockup, filter chips,
mask emails, GB/TB over %). ChatGPT stricter on MEGA (SDK first);
Gemini supplied the OneDrive draft.
