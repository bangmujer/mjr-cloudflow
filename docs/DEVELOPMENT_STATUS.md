# MJR CloudFlow — Development Status

> Audit record. Updated when a phase gate is met or a design
> changes. Claims in this file require evidence (CI run, device
> log, or recorded measurement); anything without evidence is
> marked **unverified**.

Last audit: **2026-12-10** (repository inspection, no build run).

## 1. Repository state

- Local path: `~/workspace/drive-upload-ios`
- **Not a git repository** (no `.git`, no history). Nothing has
  been committed anywhere from this directory.
- GitHub: `bangmujer/drive-upload-ios` — empty, public, created
  via browser 2026-12-10 06:22 WIT, verified empty (`409 Git
  Repository is empty`). A snapshot push of the local files was
  **declined by the user** (approval denied) and was not retried.
  No commits, no releases, no IPA exist for this project.
- App name: **MJR CloudFlow** (renamed from "Drive Upload"
  2026-12-10; bundle `com.bangmujer.mjrcloudflow`, scheme
  `com.bangmujer.mjrcloudflow`, IPA `mjrcloudflow-unsigned.ipa`).
  Repository name decision (2026-12-16): rename to
  `mjr-cloudflow`; renamed and verified 2026-12-16 (public, empty). Distribution decision (2026-12-16): unsigned
  IPA via TrollStore.
- Version: 1.0.0 (`MARKETING_VERSION`, `CURRENT_PROJECT_VERSION: 1`).

## 2. File inventory (audited)

| File | Lines | What it is |
|---|---|---|
| `Sources/MJRCloudFlowApp.swift` | 21 | `@main` app, creates `DriveAuth` + `UploadStore` |
| `Sources/ContentView.swift` | 287 | Single upload screen + progress + segment grid + log |
| `Sources/SettingsView.swift` | 122 | Auth settings (OAuth client ID, pasted token, toggles) |
| `Sources/DriveAuth.swift` | 324 | OAuth PKCE, token refresh, Keychain helper, `DriveAbout` |
| `Sources/UploadStore.swift` | 571 | Sequential resumable upload loop, checkpoint, retry, Live Activity calls |
| `Sources/UploadLiveActivityCenter.swift` | 61 | ActivityKit start/update/end (throttled) |
| `Sources/DriveLogoView.swift` | 47 | Logo drawn with SwiftUI paths |
| `LiveActivity/UploadActivityAttributes.swift` | 81 | Shared ActivityKit attributes |
| `LiveActivity/UploadLiveActivityWidget.swift` | 103 | Dynamic Island + Lock Screen views |
| `LiveActivity/Info.plist`, `Info.plist` | — | Extension/app plist placeholders (XcodeGen overwrites from `project.yml`) |
| `project.yml` | 82 | XcodeGen: iOS 16.0 app + iOS 16.1 extension, 0 packages |
| `.github/workflows/build-ipa.yml` | 59 | Unsigned archive/IPA, versioned + rolling releases |
| `tools/make_app_icon.py` | 60 | Draws AppIcon PNGs with PIL (no binary assets in repo) |
| `Sources/Assets.xcassets/AppIcon.appiconset/Contents.json` | — | Icon manifest; PNGs generated in CI, git-ignored locally |
| `README.md`, `CHANGELOG.md`, `.gitignore` | — | Indonesian README, v1.0.0 changelog, ignores generated icons/build |
| `icon-concept/` | — | AI logo concept (WebP + JSON), not part of the build |
| `docs/` (7 files) | — | Architecture document set (this audit's output) |

Total Swift + config: ~1,818 lines including project/workflow/
icon script. **Zero third-party dependencies. Zero tests.**
No `Tests/` directory, no backend, no Android, no macOS target.

## 3. What works (code-complete, device-unverified)

"Code-complete" means the code path exists and was reviewed in
the audit. **None of it has been compiled** (no Xcode in this
environment) or run on a device. The first CI build is the first
compile check.

| Capability | Evidence in code | Device verified? |
|---|---|---|
| Google OAuth PKCE login | `DriveAuth.signInWithGoogle`, S256 challenge, custom-scheme redirect | **No** |
| Token refresh (single account) | `validAccessToken`, refresh via `oauth2.googleapis.com/token` | **No** |
| Pasted access/refresh token | `savePastedAccessToken`, Keychain storage | **No** |
| Connection test (About/quota) | `fetchAbout`, Drive `about` endpoint | **No** |
| File pick (Files, security-scoped bookmark) | `handlePicked`, bookmark + `fileSize`/`mimeType` | **No** |
| Resumable session creation | `startSession`, `uploadType=resumable`, metadata + parents | **No** |
| Sequential chunk upload (1–60 parts, 256 KiB aligned) | `runUpload`, `putChunkWithRetry`, temp slice files (1 MiB copy steps, never whole-file in memory) | **No** |
| Status query / resume | `queryStatus`, 308 + `Range`, checkpoint JSON in Application Support | **No** |
| Retry (×5, backoff 1/2/4/8s), 401 refresh-once, 429/5xx retry, stall >5 | `putChunkWithRetry`, `UploadError.stalled` | **No** |
| Pause / resume / cancel | `pauseUpload`, `cancelUpload`, checkpoint save/delete | **No** |
| Live Activity (start/update/end, 1s throttle) | `UploadLiveActivityCenter`, widget, `NSSupportsLiveActivities` | **No** |
| Keep screen on while uploading | `isIdleTimerDisabled` + background-task grace period | **No** |
| App icon generation | `make_app_icon.py` (verified locally: PNGs generated, triangle + arrow render correctly) | N/A |
| CI workflow syntax | YAML parses; XcodeGen config parses | **No** (never run) |

## 4. What does NOT exist

- Browsing, download, rename, delete, move, copy, search,
  storage info UI, multi-account, or any provider besides
  Google Drive upload.
- Transfer queue, history, profiles, bandwidth limit, checksum
  verification, concurrent files/parts.
- Navigation shell (7 sections), design system, local file
  manager, FTP/SFTP/WebDAV/SMB, cloud-to-cloud, sync, ZIP,
  hashing, duplicate detection.
- macOS target, Android app, backend, database (SQLite),
  unit/integration/performance tests, lint, localisation.
- Token revocation on disconnect (local delete only), strict
  TLS session config for provider traffic (plist currently
  allows arbitrary loads — browser heritage, must be fixed in
  Phase 1), single-flight refresh, redacting logger.
- Any on-device test, speed measurement, or memory measurement.
  **No performance claim for this app has been verified.**

## 5. Known limitations (by design, stated in code/UI/README)

1. Google Drive uploads are **sequential**, not parallel
   (resumable protocol; 256 KiB alignment; 308 confirmation).
   60 parts = 60 sequential chunks. Speed is capped by upload
   bandwidth and Drive's single-stream behaviour.
2. Foreground only. iOS suspension stops the upload; resume
   is manual (Lanjutkan) from the persisted checkpoint.
   Session URIs expire after 1 week (provider behaviour).
3. One upload at a time, one account, one checkpoint file.
   A second upload overwrites the checkpoint state model
   (single-file checkpoint JSON, not a job store).
4. Uploaded file must be pickable via the Files picker with a
   resolvable security-scoped bookmark; stale bookmarks fail
   with a "pick the file again" error.
5. Pasted tokens carry unknown scope/expiry; refresh requires
   a refresh token + client ID. No OAuth verification has been
  sought; Google may show an unverified-app warning and the
   100-user testing cap applies until verification.
6. Icon PNGs are generated at build time and cannot be pushed
   via the snapshot-push path (binary); the CI workflow must
   run `make_app_icon.py` before the build (it does).

## 6. Decisions pending (user)

1. ~~Repository name~~ DECIDED 2026-12-16: `mjr-cloudflow`
   (renamed and verified 2026-12-16).
2. ~~Distribution~~ DECIDED 2026-12-16: unsigned IPA via
   TrollStore.
3. Provider priority confirmed by user 2026-12-16: not Drive
   only — MEGA and OneDrive uploads are required scope (Phase 4
   order MEGA → OneDrive). The first pushed build is Drive-only;
   MEGA/OneDrive are not in it and must not be claimed until
   their provider gates pass on device.
4. Backend: confirm "none by default" (architecture §6).
5. Android priority and SMB scope (Phase 4/5 gates).
6. Push approval: the declined snapshot push must be
   explicitly re-requested by the user before any retry.
   **Do not retry a declined push unprompted.**

## 7. Next step (per roadmap)

Phase 1 — Foundation. Decisions 1–2 were answered 2026-12-16
(repo `mjr-cloudflow`, unsigned IPA via TrollStore). No Phase 1
code was written with this audit. The immediate unblocker for
any verification is: push (on explicit re-approval) → CI build →
install on device → small-file upload test → 6 GB upload test,
recording speed, memory behaviour, and resume behaviour here.

## 8. Document index

- `docs/PROJECT_ARCHITECTURE.md`
- `docs/TECHNICAL_ROADMAP.md`
- `docs/TRANSFER_ENGINE_DESIGN.md`
- `docs/PROVIDER_INTEGRATION_DESIGN.md`
- `docs/SECURITY_DESIGN.md`
- `docs/UI_UX_DESIGN.md`
- `docs/DEVELOPMENT_STATUS.md` (this file)

## 9. Build verification (2026-12-16)

- Repository renamed to `bangmujer/mjr-cloudflow` (public).
- Code + docs pushed: commit `54c9f46` (24 files; workflow file
  added separately via web editor, commit `b49ef10`, because the
  GitHub App cannot push workflow files).
- Run #1 failed: `ModuleNotFoundError: No module named 'PIL'`
  (icon script). Fixed with a stdlib-only PNG renderer
  (commit `05e41ec`).
- Run #2 failed compile: ActivityKit APIs require iOS 16.2+
  guards; `.withSecurityScope` bookmark option is macOS-only.
  Fixed (commit `05cab72`).
- Run #3 **success**: unsigned IPA published to releases
  `v1.0.0` and `latest`, 209,476 bytes, byte-identical
  (sha256 `9218cd646fa805012b0d05b1d87c6533a2b017d49bb70bdbeeefe4f77ddf5297`).
- Still unverified: install, login, and any real upload on
  device. Green build is not proof of function.
- Provider scope confirmed by user: Drive + MEGA + OneDrive
  uploads required; this build is Drive-only.
