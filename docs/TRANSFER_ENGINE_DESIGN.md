# MJR CloudFlow — Transfer Engine Design

> Companion to `PROJECT_ARCHITECTURE.md`. This design describes the
> engine to be built in Phase 3, generalising the existing Google
> Drive upload loop. It does not describe code that exists today:
> the current implementation is one sequential loop in
> `UploadStore.swift` (see `DEVELOPMENT_STATUS.md`).

## 1. Goals

- One engine for uploads, downloads, and (where supported)
  cloud-to-cloud relay, driven by the same job/queue/scheduler.
- Correctness over advertised speed: no success before remote
  confirmation, no progress invented, no whole-file memory loads.
- Per-provider adaptation: the engine never assumes a transfer mode
  a provider cannot perform.

## 2. Core concepts

### 2.1 Job

A **job** is one user-intended transfer: one local file → one remote
object, one remote object → one local file, or one remote object →
another remote object (relay).

```text
TransferJob
├── id: UUID
├── kind: upload | download | cloudToCloud
├── accountId, providerId
├── source: LocalFile | RemoteObject
├── destination: RemoteObject | LocalFile
├── totalBytes: Int64 (0 if unknown — streaming sources)
├── state: queued | running | paused | failed | completed | cancelled
├── priority: low | normal | high
├── profileId: balanced | fast | maximum | custom
├── createdAt, startedAt, finishedAt
├── bytesConfirmed: Int64          // server-confirmed, the only progress truth
├── bytesAttempted: Int64          // sent, not yet confirmed (diagnostics only)
├── error: TransferError? + retryCount
├── checksum: expected/actual (type depends on provider)
└── sessionRef: provider session data (opaque, persisted, redacted in logs)
```

Jobs are persisted **at creation** in SQLite (see §7). The in-memory
job is a snapshot; the store is the truth across restarts.

### 2.2 Part / chunk

A job is divided into **parts**. A part is the unit of retry,
resume, and (where the provider allows it) parallelism.

```text
Part
├── jobId, index
├── offset, length: Int64
├── state: pending | inFlight | confirmed | failed
├── attempts: Int
├── etag / checksum (multipart providers)
└── lastError
```

Part sizing rules (engine-owned, provider-constrained):

- Part length is always a multiple of the provider's required
  alignment (Drive: 256 KiB; OneDrive: 320 KiB; Dropbox: 4 MiB
  recommended; S3: ≥5 MiB except last, ≤10,000 parts).
- Default part size by profile: Balanced 8 MiB, Fast 32 MiB,
  Maximum 64 MiB, Custom user-set (clamped to provider limits).
- **The "segments" control in the current UI becomes "parts per
  job"**: for sequential providers it sets part size
  (`total / segments`, aligned up); for multipart providers it
  also bounds concurrent parts. The UI must label which mode is
  active for the chosen provider — never imply parallelism a
  provider does not support.

### 2.3 Transfer modes (provider-declared)

| Mode | Meaning | Providers (design target) |
|---|---|---|
| `sequentialResumable` | One session, parts in order, server confirms a contiguous prefix | Google Drive, OneDrive upload sessions |
| `multipartParallel` | Parts uploaded concurrently, completed with part list/ETags | S3, R2, MinIO, B2 (S3-compatible), Dropbox sessions (with limits) |
| `singlePut` | Whole object in one request (small files only) | WebDAV, FTP, Box (small), pCloud |
| `streamingRelay` | Bytes streamed source → destination without local persistence | Cloud-to-cloud where no server-side copy exists |
| `serverSideCopy` | Provider copies server-side; engine only polls/verified | S3 CopyObject, Drive copy, OneDrive copy (where permitted) |

The adapter declares exactly one primary upload mode and one
primary download mode. The engine selects the code path from the
declaration — there is no generic "parallel upload" path.

**Google Drive, stated plainly:** Drive's resumable upload is
`sequentialResumable`. Sixty parts means sixty sequential PUTs of
~100 MiB for a 6 GB file, resumable per part. It does not mean
sixty concurrent connections, and the engine must not attempt
concurrent PUTs to one Drive session. Speed comes from large
parts, keep-alive, foreground execution, and never restarting —
not from parallelism Drive does not offer. This constraint is
already documented in the current code and UI and must survive
every refactor.

## 3. State machine

```text
queued ──► running ──► completed
  ▲          │  ▲          ▲
  │          ▼  │          │
  └───── paused ┘     failed ──► queued (retry / user retry)
              │
              └────► cancelled (terminal; cleanup runs)
```

Rules:

- `paused` is a normal state, reachable from `queued` and `running`
  at part boundaries (and by cancelling the in-flight part's task;
  a part is only marked `confirmed` on server confirmation, so a
  cancelled in-flight part is safely retried).
- `failed` keeps the job and its confirmed parts. Retry resumes
  from the first unconfirmed part; it never restarts a confirmed part.
- `cancelled` deletes the provider session (where the API allows),
  removes temp files, and marks the job terminal. Cancellation of
  a completed job is a no-op.
- Restarts: on launch, jobs in `running`/`inFlight` are restored
  to `paused` with a "resume available" marker; nothing auto-starts
  without the scheduler's decision (user setting: auto-resume on
  launch, default off for uploads).

## 4. Scheduler

Responsibilities: order, concurrency, adaptation. Byte movement
lives in the engine; the scheduler only decides *which* jobs/parts
run and *how many* at once.

- **Queue:** FIFO within priority, with user reordering and
  priority promotion. One active job per provider by default
  (provider rate limits); concurrent *files* are the configurable
  unit, not concurrent *parts* across providers.
- **Concurrency limits (per profile):**

  | Profile | Max concurrent files | Max connections per file | Part size |
  |---|---|---|---|
  | Balanced | 2 | 1–2 (provider permitting) | 8 MiB |
  | Fast | 3 | 4 | 32 MiB |
  | Maximum | 4 | 8 | 64 MiB |
  | Custom | 1–6 | 1–16 (clamped by provider cap) | 1–256 MiB |

  "Connections per file" is **capped by the provider adapter's
  declared maximum** (Drive: 1). The UI shows the effective value,
  not just the requested one.
- **Adaptive concurrency (AIMD):** start at the profile value;
  on sustained 429/5xx or falling throughput, halve concurrency
  and increase part size; on sustained clean completions, step
  back up. Adaptation is per provider+account, persisted as a
  hint, and never exceeds the provider cap. No adaptation decision
  is made from a single failed request.
- **Scheduling windows (optional, Phase 6):** user-defined active
  hours / Wi-Fi-only / unmetered-only gates, evaluated by the
  scheduler, not by jobs.

## 5. Retry and error handling

Retry policy (per part, engine-owned):

- Retryable: 408, 429, 500, 502, 503, network timeout/reset.
  Backoff: exponential with jitter, base 1s, ×2, cap 60s, max
  5 attempts per part by default (profile-configurable 0–10).
  Honour `Retry-After` when present (seconds or HTTP date).
- Auth: 401 → refresh token once, then retry the part once.
  Second 401 → job fails with `authExpired`, user must re-login.
  Never loop refresh.
- Non-retryable: 400 (except provider-documented transient
  variants), 403 (quota/permission — surface the provider's
  message), 404 (session gone → new session from confirmed
  offset if the provider allows status query, else restart job
  with user confirmation), 409 (conflict/version), 413 (too
  large — fail with the provider limit in the message), 416
  (range invalid — re-query confirmed offset, then retry once).
- **Stall detection:** if a part completes with no newly
  confirmed bytes repeatedly (current code: >5), fail the job
  with `stalled` instead of looping forever.
- Every retry is logged with attempt number, HTTP status, and
  `Retry-After` value. Tokens and file contents are never logged.

## 6. Speed, ETA, bandwidth

- Speed is measured from **confirmed bytes over a rolling window**
  (last ~5s, EMA α=0.3 per confirmed part, as in the current code),
  never from bytes merely sent. ETA = remaining / speed, shown
  as "—" until a stable sample exists.
- **Bandwidth control:** a token-bucket limiter shared per job
  (and optionally global), implemented at the buffer-write layer
  so it applies to uploads, downloads, and relay equally. Limits
  are in bytes/s, 0 = unlimited. The limiter must not buffer
  unbounded data to enforce a limit — it paces reads.
- Live Activity / UI updates are throttled (≥1s, or on part
  boundary / state change), matching ActivityKit limits.

## 7. Persistence

SQLite (WAL mode) in Application Support, one database,
versioned migrations. Tables (full schema in
`PROJECT_ARCHITECTURE.md` §-companion; summary here):

- `accounts` — provider, display name, scopes, token reference
  (Keychain item id only, never the token), quota cache.
- `transfer_jobs` — job fields above, plus `session_ref` (opaque
  JSON, provider-defined, **excluding secrets**).
- `transfer_parts` — per-part state for resume and multipart
  completion lists.
- `activity_log` — append-only job events (state changes, errors,
  confirmations) for the Activity screen and diagnostics export.
- `settings` — profiles, limits, scheduler preferences.

Rules: every state transition that matters for resume is a
transaction (job + parts). Temp/slice files live in
`tmp/` and are keyed by job+part; orphan cleanup runs on launch.
The legacy single-JSON checkpoint in the current code is replaced
by this store in Phase 1; the migration must preserve the one
in-flight upload's session URI and confirmed offset, or explicitly
discard it with a user-visible note (no silent loss).

## 8. Streaming and memory

- Sources: `FileHandle` seek + bounded reads (1 MiB steps), or
  provider streaming responses. Sinks: file writes through a
  bounded buffer, or provider upload from a temp slice file
  (current approach, retained for Drive) / streaming body
  (multipart providers, via provider SDK / streamed request).
- In-flight buffers: at most `connectionsPerFile × partBuffer`
  per job, with partBuffer ≤ 8 MiB. A 100 MiB Drive part is never
  held in memory as `Data`; it is a temp file streamed by
  `URLSession`.
- Hashing streams alongside transfer (SHA-256 / MD5 / CRC32C as
  the provider requires) without a second read pass where
  possible. Verification: compare provider-returned hash after
  completion; on mismatch, mark failed (do not report success),
  keep the remote object untouched if the provider supports
  delete-on-mismatch, and offer retry.
- Downloads: HTTP `Range` parts for multipart-capable providers;
  single-stream resume via `Range` + status query otherwise.
  Parts are written to part files and assembled in order, then
  verified before the temp file is moved into place. A download
  is never exposed to the file manager before verification.

## 9. Background execution

- **Foreground first.** The engine's primary session is a
  foreground `URLSession` (current behaviour): full speed, full
  control, stops on suspension.
- **Background sessions (Phase 3 research, per provider):** only
  where the protocol fits background `URLSession` semantics
  (discrete tasks, delegate completion, no custom streaming
  bodies). Drive resumable chunks via background tasks are
  *possible* but constrained; S3 multipart via background tasks
  is more natural. Each provider adapter declares
  `supportsBackground: Bool` with evidence from a device test,
  not from documentation alone.
- Regardless of session type, **the job store is the resume
  mechanism**. Background completion handlers only wake the app
  to reconcile confirmed offsets; they never invent progress.

## 10. Cloud-to-cloud

Three modes, labelled in UI exactly as named here:

1. **Server-side copy** — provider API copies without bytes
   leaving the provider (fastest, preferred where available).
2. **Streaming relay** — engine streams source → destination
   through bounded buffers, no local file (default fallback).
3. **Device-mediated** — download to temp, then upload (only
   when relay is impossible, e.g. protocol mismatch; temp file
   deleted on completion/cancel, user warned about local space).

Relay jobs reuse the same part/retry/verification machinery:
the "part" is a byte range read from the source and written to
the destination session. Source and destination are each verified
(checksum/size) before the job completes.

## 11. Testing the engine (gates, not claims)

- Unit: state machine transitions, part sizing/alignment per
  provider, retry/backoff arithmetic, token bucket, stall
  detection, checkpoint migration — run in CI on every push.
- Integration (sandbox accounts, opt-in, never in default CI):
  upload/download/resume per provider, token expiry mid-job,
  network interruption (proxy kill), 429 handling, checksum
  mismatch, cancel cleanup, restart recovery.
- Performance: 6 GB upload/download on device, memory ceiling
  (no growth with file size), throughput vs. speedtest baseline,
  battery/thermal observation. Results recorded in
  `DEVELOPMENT_STATUS.md`; no performance claim without a
  recorded run.
