# MJR CloudFlow — Security Design

> This document states security requirements. It is not a claim
> that they are implemented: today only the items marked
> **Implemented** in §8 exist. Everything else is a requirement
> for the phase that introduces the capability.

## 1. Threat model (plain language)

Protect against:

- **Token theft from the device** (another app, backup extraction,
  device loss): tokens must live in OS secure storage, never in
  files, logs, screenshots, or backups in plaintext.
- **Network interception:** all provider traffic over TLS (or
  SSH for SFTP) with system validation. No downgrade, no
  plaintext fallback for internet hosts.
- **Credential confusion:** the wrong account's token used for
  another account's files; a pasted token reused beyond its
  scope; a revoked token kept alive locally.
- **Malicious or mistaken server:** a server presenting a wrong
  certificate or host key must fail loudly, never silently
  connect. A provider returning unexpected data must not
  corrupt local files or be reported as success.
- **Log leakage:** diagnostics are the most common way tokens
  escape. Logs are redacted by construction (see §6).

Out of scope (stated, not ignored): device-level compromise
(jailbreak/root with full OS access), provider-side breaches,
and the security of the providers themselves. The app cannot
protect tokens on a fully compromised OS; it can only avoid
making theft trivial.

## 2. Authentication

### 2.1 OAuth 2.0 + PKCE (all OAuth providers)

- Authorization Code flow with PKCE (S256), `ASWebAuthenticationSession`
  on Apple platforms, Custom Tabs / system browser on Android.
  No embedded WebView credential entry, no password grant.
- `state` + `nonce` where the provider supports them; redirect
  URIs are app-owned custom schemes (Apple) / App Links
  (Android), registered per app, never `https` loopback on mobile.
- Scopes: **least privilege, per provider**, reviewed in
  `PROVIDER_INTEGRATION_DESIGN.md` §3. In particular:
  - Google Drive: start with `drive.file` (app-created files
    only). Full `drive` scope is a separate decision requiring
    Google verification review and a user-facing explanation
    of why browsing all files is needed.
  - OneDrive/Dropbox/Box: read/write files only; no mail,
    contacts, or profile scopes beyond identity.
- The OAuth **client ID is a public identifier**, not a secret;
  it may live in app configuration. Client *secrets* are never
  embedded in a distributed app. Public clients use PKCE only.
- Token responses are handled in memory, stored immediately in
  secure storage, and never written to logs, files, or crash
  reports. The authorization `code` is single-use and discarded
  after exchange.

### 2.2 Token lifecycle

- Access tokens: short-lived, held in memory during a session,
  persisted only in Keychain/Keystore when the provider requires
  it for background/resume flows.
- Refresh tokens: persisted in Keychain/Keystore, keyed by
  account id. Refresh happens in the Auth module, once per
  expiry, with a single-flight guard (concurrent 401s trigger
  one refresh, not N).
- Expiry handling: proactive refresh at `expiry − 60s`. A 401
  triggers one forced refresh + one retry; a second 401 fails
  the job as `authExpired` and marks the account "needs login".
- Disconnect: revoke at the provider where an endpoint exists
  (Google, Dropbox, Box, Microsoft), then delete local tokens
  and the account's cached metadata. Disconnect must work
  offline too (local deletion first, revocation best-effort
  queued — never block disconnect on network).
- Pasted tokens (current Google Drive fallback): treated as
  untrusted input — stored in Keychain, scope unknown, expiry
  assumed 1h unless the provider reports otherwise, no refresh
  unless a refresh token is also supplied. The UI must say
  "pasted token — scope/expiry unknown" rather than implying
  a full login.

### 2.3 Non-OAuth credentials

- S3-style keys, FTP/WebDAV/SMB passwords, SSH private keys:
  Keychain (Apple) / EncryptedSharedPreferences + Keystore
  (Android). Never in `UserDefaults`, SQLite, plist, or logs.
  SQLite stores only a *reference* (account id + keychain item
  identifier).
- SSH keys: generated in secure storage where possible;
  imported keys are stored as Keychain items, never copied to
  the app's file container in plaintext.
- Passwords are never shown after entry. Show only "saved"
  state and a change/remove action.

## 3. Secure storage

| Platform | Store | Items |
|---|---|---|
| iOS/macOS | Keychain (`kSecClassGenericPassword`, `AfterFirstUnlock`, no iCloud sync unless user opts in) | OAuth tokens, API secrets, passwords, SSH keys, host-key fingerprints |
| Android | Android Keystore + EncryptedSharedPreferences / EncryptedFile | Same set |
| Both | SQLite (app container) | Account metadata, job state, settings — **no secrets** |

Rules:

- Keychain/Keystore access is through one `SecureStore` protocol
  in Core/Security. No file in Providers or Features touches
  `Security`/`Keystore` APIs directly.
- No secret is ever put in a URL query string, a filename, a
  log line, an analytics event, or a crash report.
- Backups: Keychain items are excluded from unencrypted backups
  by the OS defaults; the app must not add its own export of
  credentials. Transfer job state may be backed up; session
  references containing secrets may not — session refs are
  designed secret-free (see Transfer Engine doc §7).
- On first launch after install on a new device, accounts must
  re-authenticate. No credential migration via file export.

## 4. Transport security

- **TLS:** system validation, full chain, hostname verification.
  `NSAllowsArbitraryLoads` / cleartext overrides are forbidden
  for provider hosts. The current code sets
  `NSAllowsArbitraryLoads: true` for a browser product's
  arbitrary web content — **that setting must not carry over**
  to CloudFlow provider traffic. Provider sessions use a
  dedicated `URLSession` configuration with default TLS policy.
  The only cleartext exception, if ever needed, is an explicit
  user opt-in for a *local-network* WebDAV/FTP server, labelled
  in UI as insecure, and never the default.
- **Certificate pinning:** not required initially; system trust
  + hostname verification is the baseline. Pinning is a Phase 7
  consideration for the app's own backend only (if one is built),
  never for provider hosts (their certificates rotate).
- **FTP/FTPS:** explicit FTPS with certificate validation.
  Plain FTP is allowed only for local-network servers with the
  same explicit insecure opt-in as above, and credentials for
  plain FTP must carry a warning at entry time.
- **SFTP/SSH:** host-key verification is mandatory. First
  connection: show fingerprint (algorithm, SHA-256, key type)
  and require explicit user approval (TOFU), stored per
  host+port. Changed host key → hard failure with the old/new
  fingerprints shown; never auto-accept, never fall back to
  password auth to bypass it. Known-hosts store lives in
  Keychain-backed secure storage, not in a plaintext file.
- **SMB:** signing/encryption per the SMB library's capabilities;
  NTLMv1 forbidden. (SMB remains highest-risk; see Provider doc.)

## 5. MEGA cryptography (separate review gate)

MEGA's client-side encryption is a security-critical subsystem,
not a normal provider adapter:

- Key derivation, chunk encryption, and file-key handling must
  follow MEGA's published model exactly, reviewed before any
  upload/download code runs against a real account.
- Master keys are derived in memory, stored only in the
  Keychain-wrapped form MEGA specifies, never logged, never
  written to SQLite.
- No MEGA implementation may ship with encryption disabled,
  stubbed, or "for testing" — a MEGA adapter that cannot prove
  round-trip encryption/decryption against known test vectors
  does not ship, even behind a flag.
- Test vectors and the review record are stored with the
  implementation (not in this document).

## 6. Logging, diagnostics, and privacy

- Logs contain: timestamp, provider, account display name
  (never id/token), operation, object id/name, sizes, HTTP
  status, retry counts. They never contain: tokens, keys,
  passwords, authorization headers, request bodies, file
  contents, or full URLs with credentials.
- Redaction is enforced at the logging boundary: the logger
  accepts structured fields and redacts known-sensitive keys
  (`Authorization`, `token`, `key`, `password`, `secret`)
  recursively. Ad-hoc `print` of network objects is forbidden
  in provider/engine code (lint rule in Phase 1).
- Diagnostics export is user-initiated only, from the Activity
  screen, and shows the user exactly what will be exported
  before sharing. No automatic upload of diagnostics.
- Analytics: none by default. If ever added, it is opt-in,
  aggregated, and contains no account identifiers or file names.
- Privacy manifest / nutrition label (Apple) must list: network
  access to provider hosts, Keychain use, file access, and
  (if added) any analytics — updated whenever a provider is added.

## 7. Local file safety

- The app only writes inside its own container, the user's
  chosen download folder, or a Files-provider location the user
  explicitly picked. It never writes to another app's container.
- Downloads are assembled in temp files and moved into place
  only after verification; a failed/cancelled download leaves
  no partial file at the destination.
- Deletes/overwrites require the provider's semantics (trash
  where supported, explicit confirmation in UI for permanent
  delete). No silent destructive operation from a background job.
- File previews use system viewers (`QuickLook`) where possible
  rather than custom parsers for untrusted content.

## 8. Current state vs. requirements

| Requirement | Status today |
|---|---|
| OAuth + PKCE (Google) | **Implemented** (`DriveAuth.swift`): PKCE S256, ASWebAuthenticationSession, refresh, Keychain tokens |
| Keychain token storage | **Implemented** (generic-password items, `AfterFirstUnlock`) |
| Least-privilege scope (`drive.file`) | **Implemented** |
| Pasted-token fallback | **Implemented** (Keychain; scope/expiry unknown — UI wording must be added in Phase 1) |
| Token revocation on disconnect | **Not implemented** — `signOut()` deletes locally only; add revoke call in Phase 2 |
| Single-flight refresh | **Not implemented** — concurrent 401s can refresh concurrently; add in Phase 1 |
| TLS policy for provider traffic | **Gap** — app plist currently allows arbitrary loads (browser heritage); provider session must use strict config (Phase 1) |
| SSH host-key verification | **Not applicable yet** — no SFTP code exists |
| Log redaction enforcement | **Partial** — current logs avoid tokens by discipline, not by a redacting logger; add logger in Phase 1 |
| MEGA crypto | **Not started** — review gate required |
| Security tests | **None** — no test target exists yet |

## 9. Security review gates

- Phase 1 exit: SecureStore protocol + redacting logger + strict
  TLS session + revocation + single-flight refresh, each with
  a unit test.
- Per-provider exit: auth review (scopes, refresh, revoke) before
  the provider is listed in the UI.
- Phase 7: full audit — dependency review, plist/entitlement
  review, log sweep for secrets, OAuth verification status per
  provider, and a recorded penetration-style checklist (token
  theft, MITM with invalid cert, host-key change, revoked token
  reuse, cancelled-transfer cleanup).
