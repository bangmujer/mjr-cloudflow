# MJR CloudFlow — Technical Roadmap

> Phases are sequential and gated. A phase is done only when its
> exit criteria are met **and verified on device** where stated.
> No dates are promised in this document; sequencing and gates
> are the commitment. Sizes are relative (S/M/L) for planning,
> not hour estimates.

## Phase 0 — Architecture (this document set) ✅ Done

- Repository audit, architecture, engine, provider, security,
  and UI/UX designs, status record.
- **Exit:** the 7 documents in `docs/` exist and are consistent
  with the audited code. No code changed.
- **Gate: PASSED 2026-12-16** — repository `mjr-cloudflow`,
  distribution unsigned IPA via TrollStore (§8 of
  `PROJECT_ARCHITECTURE.md`).

## Phase 1 — Foundation (M)

*Goal: the abstractions Phase 2+ need, without behaviour change
to the one working upload.*

- Extract: `CloudProvider` protocol + `CapabilitySet` +
  `ProviderError` mapping; `Account` model (multi-account ready,
  one account migrated); `SecureStore` protocol (Keychain impl);
  redacting logger; strict TLS provider session config; SQLite
  store (accounts, jobs, parts, activity) with migration of the
  single legacy checkpoint (preserve or explicitly discard with
  a user-visible note).
- Single-flight token refresh; token revocation on disconnect.
- Navigation shell: 7 sections with honest unavailability states;
  design tokens (colours, type, components) applied to the
  existing upload screen.
- First unit-test target + CI test job (Core + mapping tests).
  No test is claimed passed unless CI ran it.
- **Exit criteria:** existing Drive upload still works on device
  end-to-end (small file, then 6 GB file, pause/resume across
  restart); unit tests green in CI; no secrets in logs (log
  sweep); architecture docs updated if any design changed.
- **Risks:** checkpoint migration edge cases; XcodeGen project
  restructure breaking the unsigned build (mitigate: one
  restructure commit, verify CI immediately).

## Phase 2 — Google Drive, complete (M)

*Goal: Drive as a full provider, not just an uploader.*

- Browse/list (paginated), create folder, rename, delete, move,
  search, storage info, metadata.
- Download (single-stream resume via Range + status query),
  verified before exposure.
- Multi-account (2+ Drive accounts, per-account tokens/scopes).
- Scope decision: `drive.file` vs. full `drive` — made here,
  with Google verification implications documented before any
  scope change.
- File Manager section backed by Drive + local browsing.
- **Exit criteria:** each operation verified on device against
  a real account, including: folder with >100 items (pagination),
  rename/move/delete round-trip, download resume after kill,
  second account isolation (no token mix-up), expired-token
  mid-transfer recovery. Capability matrix corrected to observed
  behaviour.

## Phase 3 — Transfer Engine (L)

*Goal: the engine in `TRANSFER_ENGINE_DESIGN.md`, generalised
from the Drive loop.*

- Job/queue/scheduler, profiles (Balanced/Fast/Maximum/Custom),
  adaptive concurrency, bandwidth token bucket, part store,
  checksum verification, transfer history, Transfers dashboard
  UI (queue, filters, detail, diagnostics).
- Background-session research per provider (evidence-based
  `supportsBackground` flags); foreground remains the fast path.
- Extract Core into folder modules; evaluate SPM extraction gate.
- **Exit criteria:** concurrent-file queue + pause/resume/cancel/
  retry all verified on device; 6 GB upload memory-flat
  (recorded measurement); interruption + restart recovery
  recorded; no invented progress (audit: progress source is
  confirmed bytes only).

## Phase 4 — Multi-cloud (L, per provider M)

*Order: MEGA → OneDrive → Dropbox → Amazon S3 → Cloudflare R2
→ MinIO/Backblaze B2 (S3 module reuse).*

- Each provider is its own increment with its own gate (auth,
  browse, transfer, capability correction, error-mapping tests).
- MEGA first in order but gated by its crypto review — if the
  review fails, MEGA swaps order with OneDrive rather than
  blocking the phase.
- Box and pCloud follow only if Phase 4 stays on track; they
  are explicitly deprioritised, not dropped silently.
- **Exit criteria (per provider):** the five gate items in
  `PROVIDER_INTEGRATION_DESIGN.md` §5, verified on device.
  Phase exit: ≥3 providers beyond Drive passing gates.

## Phase 5 — Remote servers (M/L)

*FTP, explicit FTPS, SFTP, WebDAV, SMB (last, cuttable).*

- Server profiles, credential/Keychain handling, host-key TOFU
  (SFTP), certificate validation (FTPS), diagnostics, two-pane
  browser, directory sync (dry-run first).
- SMB decision gate at phase start: library availability +
  security review; if it fails, SMB is removed from scope by
  explicit user decision, documented in the status file.
- macOS Catalyst evaluation gate (same phase): does the iPad
  layout + toolbar meet the macOS bar? If not, scope the native
  AppKit work separately — do not start it inside this phase.
- **Exit criteria:** each protocol verified against a real
  server (local test server counts if recorded); host-key
  change correctly refuses; sync dry-run matches applied result.

## Phase 6 — Advanced features (L)

- Cloud-to-cloud transfer (server-side copy → streaming relay →
  device-mediated, labelled as such), file synchronisation,
  duplicate detection, ZIP/hash/storage analyser, automation
  (scheduling windows, auto-resume rules).
- Backend relay **only if** a §6 trigger in the architecture doc
  is met and approved; otherwise this phase is device-only.
- Android app (Kotlin/Compose) starts here at the earliest —
  only after the iOS engine is proven — sharing capability
  specs and test vectors, not code.
- **Exit criteria:** cloud-to-cloud verified for at least two
  provider pairs (one server-side, one relay); sync verified
  with dry-run + conflict handling; Android decision recorded
  (build / defer / cut).

## Phase 7 — Production (M)

- Security audit (see `SECURITY_DESIGN.md` §9), performance
  optimisation from recorded measurements, cross-platform
  testing, OAuth verification status per provider, App Store /
  distribution decision executed, documentation (user guide,
  provider setup guides, privacy summary), localisation
  decision (Indonesian-first vs. English-first).
- **Exit criteria:** audit checklist complete with evidence;
  release build installable from the chosen distribution route;
  known limitations published in-app and in README; no
  "coming soon" UI for unimplemented function.

## Cross-cutting rules (all phases)

1. One provider / one engine feature per change; small commits;
   CI green + device verification before the next increment.
2. Docs updated in the same change that changes a design
   (capability matrix, security status, roadmap status).
3. No new dependency without a recorded justification (licence,
   maintenance, size, security). Zero-dependency baseline is
   a feature, not an accident.
4. Every phase ends with a status update in
   `DEVELOPMENT_STATUS.md`: what was verified, on which build,
   with what evidence — and what remains unverified.
5. If a phase's gate cannot be met (e.g. a provider API refuses
   the needed operation), the scope changes by explicit decision
   and is recorded; the engine is never bent to pretend the
   operation exists.
