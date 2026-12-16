# MJR CloudFlow — Project Architecture

> Status: **Architecture proposal only.** No Phase 1 implementation was
> started with this document. The only code in the repository is the
> pre-existing single-provider Google Drive uploader described in
> `DEVELOPMENT_STATUS.md`. Nothing in that code was rewritten or deleted
> for this proposal.

Tagline: *One App. Every Cloud. Maximum Speed.*

## 1. What this product is — and is not

MJR CloudFlow is a **universal multi-cloud storage manager and file
transfer application**. It browses, uploads, downloads, and moves files
across many providers from one interface, with a transfer engine that
is honest about what each provider's API can actually do.

It is **not**:

- a sync engine that mirrors whole accounts in the background
  (iOS cannot guarantee that; see §7);
- a VPN, proxy, or storage service of its own — files live on the
  providers, never on MJR infrastructure by default;
- a UI prototype. Every screen must be backed by a real provider
  operation or be explicitly marked unimplemented (see Rule 7 in the
  master prompt: never fabricate functionality).

## 2. Repository audit — starting point (2026-12-10)

Audited at `~/workspace/drive-upload-ios` (local only, **not a git
repository**, not pushed; the empty public GitHub repository
`bangmujer/drive-upload-ios` exists but has no commits — push was
declined by the user and was not retried).

| Area | Found |
|---|---|
| Code | 9 Swift files, ~1,650 lines, 0 third-party dependencies, 0 tests |
| App target | iOS 16.0, Swift 5.10, XcodeGen (`project.yml`), bundle `com.bangmujer.mjrcloudflow`, unsigned |
| Extension | Live Activity widget, iOS 16.1, ActivityKit |
| Build | GitHub Actions, macOS 15, unsigned IPA, versioned + rolling releases |
| Provider | Google Drive only, one account, `drive.file` scope |
| Transfer | One foreground upload at a time, sequential resumable chunks (1–60), checkpoint JSON, retry ×5 with backoff |
| Auth | OAuth 2.0 + PKCE, Keychain tokens, pasted-token fallback |
| UI | One upload screen + Settings sheet, Indonesian text, no tabs, no design-system file |
| Platforms | iOS/iPadOS only (same target). No macOS, Android, or backend code exists. |

Full inventory, gaps, and verification status: `DEVELOPMENT_STATUS.md`.

**Consequence:** this is a Phase 2 seed (Google Drive upload), not a
foundation. Phase 1 below must first extract the abstractions the
current code lacks — provider interface, account model, transfer job
model, persistent store — before a second provider is added. Adding
MEGA or OneDrive on top of `UploadStore` as written would duplicate
the upload loop, the checkpoint logic, and the auth handling three
times over.

## 3. Architectural principles

1. **Provider honesty.** Every capability is declared, never assumed.
   The transfer engine asks the provider adapter what it can do
   (sequential vs. multipart, server-side copy, checksum type) and
   adapts. A provider that cannot do parallel multipart never gets
   parallel multipart code paths.
2. **Engine independent of UI.** The transfer engine has no SwiftUI,
   no UIKit, no ActivityKit. It exposes state through observable
   snapshots; UI, Live Activities, and (later) widgets consume them.
3. **Streaming, bounded memory.** No whole-file loads. Bounded
   buffers (1 MiB copy steps in the current code; the engine caps
   in-flight chunk buffers per job). Files larger than RAM are a
   normal case, not an edge case.
4. **Persistence before progress.** A transfer is durable the moment
   it is created. Restart, kill, and network loss are resume paths,
   not error paths.
5. **No success before remote confirmation.** A job is `completed`
   only when the provider confirms the object (metadata response,
   checksum match where supported). A finished HTTP request is not
   enough.
6. **Least privilege, local-first.** Tokens in Keychain/Keystore
   only. No backend sees user files or tokens in Phases 1–5.
   A relay backend is an opt-in Phase 6 feature with explicit
   consent, not a default hop (see §6).
7. **Small, verifiable increments.** One provider or one engine
   feature per change. A green CI build is never proof; on-device
   verification on the user's iPhone is the gate (established
   working method for this user's projects).

## 4. Module map

```
┌─────────────────────────────────────────────────────────────┐
│  Apps (thin shells, platform entry points)                  │
│  iOS/iPadOS (SwiftUI) · macOS Catalyst · Android (Compose)  │
├─────────────────────────────────────────────────────────────┤
│  Features (UI, per section, no provider knowledge)          │
│  Dashboard · Transfers · CloudDrives · FileManager ·        │
│  ServerManager · Activity · Settings                        │
├─────────────────────────────────────────────────────────────┤
│  Providers (one module per provider, behind the interface)  │
│  GoogleDrive · MEGA · OneDrive · Dropbox · S3/R2/B2/MinIO · │
│  WebDAV · FTP/FTPS · SFTP · SMB · Box · pCloud              │
├─────────────────────────────────────────────────────────────┤
│  Core (platform-neutral logic, unit-testable)               │
│  TransferEngine · Scheduler · Network · Auth · Security ·   │
│  FileSystem · Storage (persistence) · Checksums · Logging   │
├─────────────────────────────────────────────────────────────┤
│  Platform services (Keychain, Keystore, file access,        │
│  background execution, Live Activities, notifications)      │
└─────────────────────────────────────────────────────────────┘
```

Dependency rule: **Features → Providers → Core → Platform**.
Providers never import SwiftUI. Core never imports a provider.
Apps only wire modules together (dependency injection at the root).

### 4.1 Core modules and responsibilities

| Module | Owns | Must never own |
|---|---|---|
| `TransferEngine` | Jobs, parts/chunks, state machine, retries, speed/ETA, bandwidth token bucket, verification, cleanup | Provider HTTP details, UI |
| `Scheduler` | Queue order, priorities, concurrency limits, adaptive concurrency, scheduling windows | Transfer byte logic |
| `Network` | URLSession/OkHttp configuration, retry-after handling, offline detection, request logging (redacted) | Credentials |
| `Auth` | OAuth PKCE flows, token refresh, revocation, account identity, scope registry | Provider file APIs |
| `Security` | Keychain/Keystore access, host-key store, TLS policy (system validation, never disabled), log redaction | UI, network |
| `FileSystem` | Security-scoped bookmarks, slice/temp files, streaming readers/writers, hashing, ZIP | Provider logic |
| `Storage` | SQLite persistence: accounts, jobs, parts, activity, settings; migrations | Business rules |
| `Logging` | Structured, redacted logs; per-transfer diagnostics export (user-initiated) | Tokens, file contents |

### 4.2 Provider modules

Each provider module implements the interface in
`PROVIDER_INTEGRATION_DESIGN.md` and declares its capabilities.
A provider module contains, at most: auth flow wiring, REST/SDK
client, item/metadata mapping, and a transfer adapter
(`UploadSession` / `DownloadSession`). Shared HTTP, retry, and
checksum code stays in Core.

### 4.3 Feature modules

Each of the seven navigation sections is a Feature module with its
own views and view models. Feature modules talk to Core/Providers
through view-model-facing services (`AccountService`,
`TransferService`, `BrowseService`), never directly to a provider
client. This is what makes multi-account browsing possible without
per-provider UI.

## 5. Target repository structure

The master prompt's `MJRCloudFlow/` tree is adopted, adapted to the
existing XcodeGen repository. **Interim (Phases 1–3): folder modules
inside one Xcode project** — no Swift Package Manager extraction yet,
because SPM packages add unsigned-CI complexity for no benefit at
this size. Extraction to local packages is a Phase 3 exit gate if a
module exceeds ~2,000 lines or is needed by a second app target.

```
drive-upload-ios/                  # repository (rename decision pending, see §8)
├── project.yml                    # XcodeGen (single source of project settings)
├── .github/workflows/             # build-ipa.yml (+ mac.yml, android.yml later)
├── docs/                          # this architecture set (7 documents)
├── Sources/
│   ├── App/                       # MJRCloudFlowApp, composition root, DI
│   ├── Features/                  # Dashboard, Transfers, CloudDrives,
│   │                              # FileManager, ServerManager, Activity, Settings
│   ├── Providers/
│   │   ├── ProviderCore/          # CloudProvider protocol, capabilities, errors
│   │   ├── GoogleDrive/           # extracted from current UploadStore/DriveAuth
│   │   └── …                      # one folder per provider, added per phase
│   ├── Core/
│   │   ├── TransferEngine/        # jobs, parts, scheduler, bandwidth, verify
│   │   ├── Auth/                  # PKCE, token store protocol
│   │   ├── Security/              # Keychain, host keys, redaction
│   │   ├── FileSystem/            # bookmarks, streaming, hashing, ZIP
│   │   ├── Network/               # session config, retry policy
│   │   └── Storage/               # SQLite schema + migrations
│   ├── Platform/
│   │   └── LiveActivity/          # ActivityKit attributes + center (shared)
│   └── Assets.xcassets/
├── LiveActivity/                  # widget extension target sources
├── android/                       # Phase 4+ : Kotlin/Compose app (separate Gradle)
├── backend/                       # Phase 6 ONLY if relay is approved (see §6)
├── tools/                         # make_app_icon.py, scripts (no secrets)
└── Tests/
    ├── UnitTests/                 # Core + provider mapping tests
    ├── IntegrationTests/          # provider sandbox tests (marked, opt-in)
    └── PerformanceTests/          # large-file / memory / throughput harnesses
```

Migration path (non-destructive): move, don't rewrite. In Phase 1,
`UploadStore.swift` → `Providers/GoogleDrive/DriveUploadAdapter.swift`
+ `Core/TransferEngine` job shell around it, with the existing
behaviour preserved and covered by the first unit tests before any
behaviour change. `DriveAuth.swift` → `Providers/GoogleDrive/`
(auth flow) + `Core/Auth` (PKCE helpers, token store protocol).

## 6. Backend decision: none by default

**Decision: no backend in Phases 1–5.** Provider APIs are called
directly from the device. Rationale:

- Privacy: tokens and file bytes never pass through MJR servers.
- Speed: a relay adds a hop and a second transfer; it cannot make a
  single upload faster than the direct path.
- Cost/complexity: PostgreSQL + Redis + job scheduling are only
  justified when there is server-side work to do.

**Triggers that would justify a backend (Phase 6, explicit approval
required):** server-side cloud-to-cloud transfer for providers with
no server-side copy API, scheduled sync jobs that must run while all
user devices are off, or shared/team transfer queues. If built, it
is a **relay with user-scoped, short-lived delegated tokens**, never
a credential store: FastAPI + PostgreSQL for job records only,
Redis only if distributed scheduling is actually needed, files
streamed (never stored) and deleted on completion, with per-job
audit logs. No backend work is planned or estimated until a trigger
is met.

## 7. Platform strategy and hard limits

| Platform | Approach | Status |
|---|---|---|
| iOS / iPadOS | Swift + SwiftUI, one target (iPhone + iPad), foreground URLSession first | Exists (seed). Phase 1–2 target. |
| macOS | Mac Catalyst from the same target first; native AppKit only if Catalyst proves insufficient | Not started. Phase 5+ candidate. |
| Android | Kotlin + Jetpack Compose, OkHttp, WorkManager, Android Keystore; **separate app**, shared protocol/capability specs and test vectors only — no shared code | Not started. Phase 4+ candidate, only after iOS transfer engine is proven. |
| Backend | None by default (see §6) | Not started. |

**iOS background execution (hard limit, must be stated in UI and
docs):** iOS does not guarantee unrestricted background uploads.
Foreground sessions stop when the app is suspended; `URLSession`
background sessions have their own limits (chunked/resumable
protocols, delegate handling, no guarantee of completion time).
The product must therefore: keep foreground as the fast path,
persist resumable state so backgrounding is a pause (not a loss),
and never promise "upload while closed" for protocols that cannot
support it. Background URLSession support is a Phase 3 research
item per provider, not a blanket claim.

**Other hard limits to design around:** Google Drive single-stream
resumable uploads (see `TRANSFER_ENGINE_DESIGN.md`); MEGA
client-side encryption and its chunk/key model; SMB has no native
iOS API (third-party/native library risk); SFTP/FTP credential and
host-key handling; OAuth app verification for sensitive scopes
(Google/Microsoft) and the 100-user testing cap for unverified apps.

## 8. Open decisions (user input required)

1. **Repository name: DECIDED 2026-12-16 — `mjr-cloudflow`.**
   The empty public repository `bangmujer/drive-upload-ios` was renamed to `bangmujer/mjr-cloudflow` and verified
   2026-12-16 (public, still empty, same repository id).
2. **Distribution: DECIDED 2026-12-16 — unsigned IPA via
   TrollStore.** No App Store/TestFlight route for now; the
   existing unsigned-archive GitHub Actions workflow remains
   the build/release path.
3. **Android priority:** after iOS proves the engine, in parallel,
   or never? Android roughly doubles provider/auth work.
4. **Backend:** confirm "none by default" (§6), or require a relay
   from the start for cloud-to-cloud transfers?
5. **Provider scope:** confirm the Phase 4 order (MEGA, OneDrive,
   Dropbox, S3/R2) and whether SMB stays in scope given its risk.

Decisions 1–2 were answered 2026-12-16 (above). Phase 1 may
start;
decisions 3–5 can be deferred to their phase gates.

## 9. How the documents fit together

- `TECHNICAL_ROADMAP.md` — phases, exit criteria, sequencing.
- `TRANSFER_ENGINE_DESIGN.md` — jobs, parts, scheduler, verification.
- `PROVIDER_INTEGRATION_DESIGN.md` — the provider interface,
  capability matrix, per-provider notes.
- `SECURITY_DESIGN.md` — auth, storage, TLS/SSH, privacy.
- `UI_UX_DESIGN.md` — navigation, design system, per-platform UI.
- `DEVELOPMENT_STATUS.md` — audit evidence, what exists, what does
  not, and what must be verified on device.
