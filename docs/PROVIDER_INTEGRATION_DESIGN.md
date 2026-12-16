# MJR CloudFlow — Provider Integration Design

> Companion to `PROJECT_ARCHITECTURE.md` and
> `TRANSFER_ENGINE_DESIGN.md`. Capability claims below are **design
> targets to verify during each provider's implementation**, taken
> from the providers' public API documentation as understood at
> design time. Nothing in this table is implemented except Google
> Drive upload (see `DEVELOPMENT_STATUS.md`). If implementation
> finds a capability differs, this document must be corrected —
> the engine adapts to the API, not the other way round.

## 1. The provider interface

One protocol. Every provider implements it; no feature code may
bypass it.

```swift
// Illustrative Swift — exact signatures are fixed in Phase 1.

protocol CloudProvider: Sendable {
    var id: ProviderID { get }              // "googledrive", "mega", …
    var displayName: String { get }
    var capabilities: CapabilitySet { get }
    var auth: ProviderAuth { get }

    func listItems(in folder: RemoteID, page: PageCursor?) async throws -> Page<RemoteItem>
    func itemMetadata(_ id: RemoteID) async throws -> RemoteItem
    func createFolder(name: String, in parent: RemoteID) async throws -> RemoteItem
    func rename(_ id: RemoteID, to name: String) async throws -> RemoteItem
    func delete(_ id: RemoteID) async throws
    func move(_ id: RemoteID, to parent: RemoteID) async throws -> RemoteItem
    func copy(_ id: RemoteID, to parent: RemoteID) async throws -> RemoteItem  // only if supported
    func search(query: String, page: PageCursor?) async throws -> Page<RemoteItem>
    func storageInfo() async throws -> StorageInfo

    func uploadSession(for request: UploadRequest) async throws -> UploadSession
    func downloadSession(for item: RemoteItem, range: ByteRange?) async throws -> DownloadSession
    func serverSideCopy(_ id: RemoteID, to parent: RemoteID) async throws -> RemoteItem // only if supported
}

struct CapabilitySet: OptionSet {
    // Browsing / management
    static let browse, createFolder, rename, delete, move, copy, search
    static let storageInfo, versioning, sharingLinks, trash
    // Transfer
    static let resumableUpload, multipartUpload, parallelParts
    static let resumableDownload, rangeDownload
    static let serverSideCopy, checksumMD5, checksumSHA256, checksumCRC32C
    static let backgroundTransfer
    // Auth / accounts
    static let oauth, apiKey, passwordAuth, sshKeyAuth, multiAccount
}
```

### 1.1 Shared types

- `RemoteItem`: id (opaque, provider-defined), name, kind
  (file/folder), size, modified date, mime type, parent id,
  provider-specific metadata (kept in an opaque dictionary, never
  assumed by Core).
- `Page<T>`: items + opaque cursor; empty cursor = end. No
  provider is assumed to return complete listings.
- `ProviderError`: a Core error type every adapter maps into:
  `unauthorized`, `forbidden`, `notFound`, `conflict`,
  `tooLarge(limit:)`, `rateLimited(retryAfter:)`,
  `server(status:)`, `network(underlying:)`, `cancelled`.
  The engine retries only from this mapped type — never from
  raw HTTP codes scattered through adapters.
- `UploadRequest`: source (local file handle + size + name +
  mime), destination folder, desired name, part profile,
  overwrite/conflict policy, checksum preference.
- `UploadSession` / `DownloadSession`: provider-owned session
  objects exposing `uploadPart(_:)`, `queryConfirmedOffset()`,
  `complete()`, `abort()` — the engine drives them; the adapter
  owns the wire protocol. Session state that must survive
  restart is serialisable to the job store's opaque `sessionRef`
  (no secrets inside).

### 1.2 Multi-account

Accounts are first-class: an account is `(providerId, accountId,
displayName, authSessionRef)`. The same provider can appear many
times (Personal / Work / Backup). Every provider call takes an
account; there is no global "current Drive". Token storage is
keyed by account id. The UI groups by provider but operates on
accounts. Account display names are user-editable and stored
locally.

### 1.3 Rules for adapters

1. Use official APIs/SDKs where a maintained one exists; hand-rolled
   HTTP only where the API is REST and documented.
2. Map errors at the adapter boundary. No raw SDK error reaches
   the engine or UI.
3. Never log tokens, keys, file contents, or full request bodies.
   Log provider, operation, ids, sizes, and statuses only.
4. Declare capabilities conservatively: if a capability is
   unverified on device, it is declared absent until proven.
5. One adapter, one provider. Shared S3-compatible behaviour
   (S3/R2/MinIO/B2) goes in a shared `S3Compatible` module the
   four adapters compose — not in four copies.

## 2. Capability matrix (design targets — verify per provider)

`●` supported by the API · `◐` partial / constrained · `○` not
supported · `?` must be verified during implementation.

| Provider | Browse | Upload mode | Parallel parts | Server copy | Checksum | Multi-acct |
|---|---|---|---|---|---|---|
| Google Drive | ● | Sequential resumable | ○ | ◐ (copy API) | MD5 | ● |
| MEGA | ● | Chunked, encrypted | ◐ (SDK-managed) | ○ | ? | ● |
| OneDrive | ● | Resumable session | ○ | ◐ | SHA-1/CRC? | ● |
| Dropbox | ● | Session append | ◐ (sessions) | ◐ | SHA-256 | ● |
| Amazon S3 | ● | Multipart | ● | ● (CopyObject) | MD5/CRC | ● (keys) |
| Cloudflare R2 | ● | Multipart (S3 API) | ● | ● | MD5/CRC | ● (keys) |
| MinIO | ● | Multipart (S3 API) | ● | ● | MD5/CRC | ● (keys) |
| Backblaze B2 | ● | Multipart (S3 API) / native large files | ● | ● | SHA-1 | ● (keys) |
| Box | ● | Chunked session | ◐ | ◐ | SHA-1 | ● |
| pCloud | ● | Chunked / resumable | ◐ | ○ | ? | ● |
| WebDAV | ● | Single PUT / range? | ○ | ○ | ○ | ● (servers) |
| FTP / FTPS | ● | STOR + REST resume | ○ per file | ○ | ○ | ● (servers) |
| SFTP | ● | Seekable write | ◐ (handles) | ○ | ○ | ● (servers) |
| SMB | ● | Seekable write | ◐ | ○ | ○ | ● (servers) |

Notes that change engine behaviour (read before implementing):

- **Google Drive:** resumable = sequential, 256 KiB alignment,
  308 + `Range` confirmation, 5 TB file limit, 750 GB/day upload
  cap per user. No parallel multipart, no compose. Already
  implemented (upload only); browsing/download are Phase 2.
- **MEGA:** highest-risk provider. Client-side encryption means
  the adapter must implement chunk encryption/key handling
  exactly as MEGA specifies (or use the official SDK where
  licensing/platform allows). No MEGA work starts before a
  dedicated crypto review (see `SECURITY_DESIGN.md`). Do not
  prototype MEGA with unencrypted uploads.
- **OneDrive:** upload sessions, chunk sizes must be multiples
  of 320 KiB; session expiry and conflict behaviour must be
  verified. Business vs. personal endpoints differ.
- **Dropbox:** upload sessions (`start`/`append`/`finish`),
  4 MiB recommended chunks, 350 GB single-file limit via
  sessions; rate limits are aggressive — adaptive concurrency
  matters here.
- **S3-family:** the only providers where true parallel
  multipart is a first-class design. Part size ≥5 MiB (except
  last), ≤10,000 parts, ETag list on completion. R2/MinIO/B2
  reuse the S3 module with endpoint + signature differences
  only. B2's native API is a fallback, not the primary path.
- **WebDAV:** no standard resumable upload. Single PUT; resume
  only via provider-specific extensions (verify per server).
  Declare `resumableUpload` absent unless the target server
  proves otherwise.
- **FTP/FTPS:** resume via `REST` + `STOR`/`APPE`; no checksums,
  no server copy; parallel only across *different files*.
  Explicit FTPS only; implicit FTPS is a separate profile.
- **SFTP:** seekable writes allow part-like resume; host-key
  verification is mandatory (see `SECURITY_DESIGN.md`).
- **SMB:** no native iOS/macOS API for a third-party client of
  this kind; requires a native SMB library (C interop) with
  its own security review. Highest platform risk after MEGA.
  SMB is last in Phase 5 and may be cut by user decision.

## 3. Authentication per provider

| Provider | Method | Notes |
|---|---|---|
| Google Drive | OAuth 2.0 + PKCE | Scope `drive.file` first; full `drive` scope only if browsing outside app-created files is required — decision in Phase 2 (see Security doc). Own OAuth client required. |
| MEGA | Email + password → session + master key (derived) | Never store password; store derived session only, per MEGA model. Crypto review required. |
| OneDrive | OAuth 2.0 + PKCE (MSAL or manual) | Personal + Business tenants; scopes `Files.ReadWrite`. |
| Dropbox | OAuth 2.0 + PKCE | Scopes by app permission model; refresh tokens long-lived. |
| S3 / R2 / MinIO / B2 | Access key + secret (SigV4) | Secrets in Keychain/Keystore; never in files/logs. Endpoint + region per account. |
| Box | OAuth 2.0 + PKCE | Enterprise considerations; scopes minimal. |
| pCloud | OAuth 2.0 | API host varies by region (US/EU) — per account. |
| WebDAV | Basic / Digest / Bearer | Credentials in Keychain; TLS mandatory (no plain HTTP except explicit local-network opt-in, logged). |
| FTP/FTPS | Password / client cert | Credentials in Keychain; FTPS certificate validation mandatory. |
| SFTP | Password / SSH key | Keys generated/stored in Keychain/Keystore; host-key TOFU store. |
| SMB | Username/password / Kerberos (later) | Credentials in Keychain; NTLM handling per library. |

Token refresh is the Auth module's job (see `SECURITY_DESIGN.md`):
adapters request a valid token per call; they never implement
refresh themselves. Revocation on disconnect: call the provider's
revoke endpoint where one exists, then delete local tokens.

## 4. Browsing, search, and metadata

- Listings are paginated everywhere; the file manager shows
  incremental results and a loading footer, never a blocking
  spinner for a whole folder.
- Sorting/filtering happens on loaded items; server-side search
  is used where the provider offers it, client-side filtering
  otherwise — the UI labels which is in effect.
- Metadata is cached in SQLite with a TTL per provider (default
  60s for listings, 0 for transfer-critical sizes); cache is
  invalidated on any local mutation. Cached listings are a
  convenience, never the truth for transfer decisions (sizes and
  existence are re-fetched before a transfer starts).
- Thumbnails/previews are provider-specific and Phase 6; the
  file manager in Phases 1–3 shows icons by type only.

## 5. Provider implementation order and gates

Order follows the roadmap (Drive → MEGA → OneDrive → Dropbox →
S3-family → remote servers). Each provider ships only when:

1. Auth + multi-account works on device (login, refresh, disconnect/revoke).
2. Browse + create/rename/delete/move works on device.
3. Upload + download + resume works on device, including a
   network-interruption test and a restart-recovery test.
4. Capability declarations in §2 are corrected to match what
   was actually observed.
5. Error mapping is covered by unit tests for the provider's
   documented error set.

A provider that fails its gate does not block other providers;
it stays behind a feature flag / unlisted until it passes.
