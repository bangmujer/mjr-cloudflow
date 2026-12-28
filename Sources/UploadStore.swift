import Foundation
import UIKit
import UniformTypeIdentifiers

// MARK: - Model

struct SelectedFile {
    var name: String
    var size: Int64
    var mimeType: String
    var bookmarkData: Data
}

struct DriveFileInfo: Decodable {
    var id: String
    var name: String?
    var mimeType: String?
    var size: String?
    var webViewLink: String?
}

enum UploadState: Equatable {
    case idle
    case uploading
    case paused
    case done
    case failed(String)
}

enum QueueItemState: String, Codable {
    case queued
    case uploading
    case done
    case failed
}

struct QueueItem: Identifiable, Codable {
    var id: UUID = UUID()
    var name: String
    var size: Int64
    var mimeType: String
    /// Path relatif terhadap folder akar pilihan ("" untuk file lepas,
    /// "sub/dir/file.bin" untuk isi folder).
    var relativePath: String
    /// Bookmark file itu sendiri (file lepas) — kosong untuk isi folder,
    /// yang diakses lewat bookmark folder akar + relativePath.
    var bookmarkData: Data?
    var state: QueueItemState = .queued
    var uploadedBytes: Int64 = 0
    var sessionURI: String?
    var driveFileID: String?
    var lastError: String?
    var retryCount: Int = 0

    var progress: Double {
        guard size > 0 else { return state == .done ? 1 : 0 }
        return min(1, Double(uploadedBytes) / Double(size))
    }
}

private struct PersistedQueue: Codable {
    var items: [QueueItem]
    var rootBookmarkData: Data?
    var rootName: String?
    var folderIDs: [String: String]
    var folderID: String
}

enum UploadError: LocalizedError {
    case noFile
    case emptyFile
    case sessionExpired
    case http(Int, String)
    case stalled
    case bookmarkStale

    var errorDescription: String? {
        switch self {
        case .noFile: return "Belum ada file yang dipilih."
        case .emptyFile: return "File kosong (0 byte)."
        case .sessionExpired: return "Sesi upload kedaluwarsa (404). Mulai dari awal."
        case .http(let code, let body): return "Upload ditolak HTTP \(code): \(body.prefix(160))"
        case .stalled: return "Server berulang kali tidak mengonfirmasi byte yang terkirim. Coba lagi nanti."
        case .bookmarkStale: return "Izin akses file kedaluwarsa. Pilih ulang file yang sama."
        }
    }
}

// MARK: - Store / engine

/// Mesin upload Drive: antrean file, maksimal 3 file BERSAMAAN, chunk
/// per file SEQUENTIAL.
///
/// Fakta API (Google Drive API + konfirmasi Gemini 2026-12-28): satu
/// file tidak bisa di-upload paralel multi-koneksi — tidak ada
/// multipart ala S3, PUT paralel ke satu sesi resumable ditolak.
/// Yang bisa paralel adalah file BERBEDA. Chunk perantara kelipatan
/// 256 KB, server menjawab 308 + Range. File gagal bisa di-retry
/// sendiri: sesi yang masih hidup dilanjutkan dari byte terkonfirmasi,
/// sesi kedaluwarsa (404) dibuka ulang.
@MainActor
final class UploadStore: ObservableObject {
    @Published var queue: [QueueItem] = []
    @Published var queueTitle: String?
    @Published var state: UploadState = .idle
    @Published var segmentCount: Int = 60 {
        didSet { UserDefaults.standard.set(segmentCount, forKey: "mjrcloudflow.segmentCount") }
    }
    @Published var driveName = ""
    @Published var folderID = ""
    @Published var speedBytesPerSec: Double = 0
    @Published var elapsedSeconds: Int = 0
    @Published var completedFile: DriveFileInfo?
    @Published var logLines: [String] = []
    @Published var keepScreenOn = true
    @Published var liveActivityEnabled = true

    /// File berbeda yang di-upload bersamaan (rekomendasi Gemini: 3).
    let maxConcurrentFiles = 3

    private let auth: DriveAuth
    private var uploadTask: Task<Void, Never>?
    private var rootBookmarkData: Data?
    private var rootName: String?
    private var folderIDs: [String: String] = [:]
    private var bgTask: UIBackgroundTaskIdentifier = .invalid
    private var startedAt: Date?
    private var liveActivityID: UUID?
    private var lastSpeedSample: (date: Date, bytes: Int64)?

    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.httpMaximumConnectionsPerHost = 4
        config.waitsForConnectivity = true
        config.timeoutIntervalForRequest = 120
        config.timeoutIntervalForResource = 3600
        return URLSession(configuration: config)
    }()

    var isUploading: Bool { state == .uploading }
    var hasCheckpoint: Bool { queue.contains { $0.sessionURI != nil && $0.state != .done } }
    var hasFailed: Bool { queue.contains { $0.state == .failed } }
    var failedCount: Int { queue.filter { $0.state == .failed }.count }
    var doneCount: Int { queue.filter { $0.state == .done }.count }

    var selected: SelectedFile? {
        guard let first = queue.first else { return nil }
        return SelectedFile(name: first.name, size: first.size, mimeType: first.mimeType, bookmarkData: first.bookmarkData ?? Data())
    }

    var totalBytes: Int64 { queue.reduce(0) { $0 + $1.size } }
    var uploadedBytes: Int64 { queue.reduce(0) { $0 + min($1.uploadedBytes, $1.size) } }

    var chunkSize: Int64 {
        guard totalBytes > 0 else { return 0 }
        return Self.chunkSize(forFileSize: totalBytes, segments: segmentCount)
    }

    static func chunkSize(forFileSize size: Int64, segments: Int) -> Int64 {
        guard size > 0 else { return 0 }
        let unit: Int64 = 262_144
        let bySegments = (size + Int64(max(1, segments)) - 1) / Int64(max(1, segments))
        let floor: Int64 = 8 * 1_048_576
        let cap: Int64 = 32 * 1_048_576
        let raw = min(cap, max(floor, bySegments))
        return ((raw + unit - 1) / unit) * unit
    }

    var currentSegmentIndex: Int {
        guard totalBytes > 0 else { return 0 }
        return min(Int(progress * Double(segmentCount)), segmentCount - 1)
    }

    var progress: Double {
        guard totalBytes > 0 else { return queue.isEmpty ? 0 : (doneCount == queue.count ? 1 : 0) }
        return min(1, Double(uploadedBytes) / Double(totalBytes))
    }

    var etaSeconds: Int? {
        guard speedBytesPerSec > 0, totalBytes > uploadedBytes else { return nil }
        return Int((Double(totalBytes - uploadedBytes) / speedBytesPerSec).rounded())
    }

    init(auth: DriveAuth) {
        self.auth = auth
        let saved = UserDefaults.standard.integer(forKey: "mjrcloudflow.segmentCount")
        if saved >= 1, saved <= 60 { segmentCount = saved }
        keepScreenOn = UserDefaults.standard.object(forKey: "mjrcloudflow.keepScreenOn") as? Bool ?? true
        liveActivityEnabled = UserDefaults.standard.object(forKey: "mjrcloudflow.liveActivity") as? Bool ?? true
        restoreQueue()
    }

    // MARK: Log

    func log(_ message: String) {
        let time = Self.timeFormatter.string(from: Date())
        logLines.append("[\(time)] \(message)")
        if logLines.count > 60 { logLines.removeFirst(logLines.count - 60) }
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    // MARK: File / folder picking

    func handlePicked(url: URL) {
        handlePickedFiles(urls: [url])
    }

    func handlePickedFiles(urls: [URL]) {
        var items: [QueueItem] = []
        for url in urls {
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            do {
                let values = try url.resourceValues(forKeys: [.nameKey, .fileSizeKey, .isDirectoryKey])
                if values.isDirectory == true {
                    log("Folder dilewati di picker file: \(url.lastPathComponent). Pakai tombol Pilih Folder.")
                    continue
                }
                let name = values.name ?? url.lastPathComponent
                var size = Int64(values.fileSize ?? 0)
                if size == 0, let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
                   let num = attrs[.size] as? NSNumber {
                    size = num.int64Value
                }
                let bookmark = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
                items.append(QueueItem(name: name, size: size, mimeType: Self.mimeType(for: url),
                                       relativePath: "", bookmarkData: bookmark))
            } catch {
                log("Gagal membaca \(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        guard !items.isEmpty else { return }
        queue = items
        rootBookmarkData = nil
        rootName = nil
        folderIDs = [:]
        queueTitle = items.count == 1 ? items[0].name : "\(items.count) file"
        driveName = items.count == 1 ? items[0].name : ""
        resetRunState()
        log("Dipilih: \(queueTitle ?? "") · total \(ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file))")
        persistQueue()
    }

    func handlePickedFolder(url: URL) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        do {
            let bookmark = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
            let root = url.standardizedFileURL
            var items: [QueueItem] = []
            var dirs: [String] = []
            let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .isHiddenKey, .nameKey]
            guard let enumerator = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles],
                errorHandler: { _, _ in true })
            else {
                log("Folder tidak bisa dibaca.")
                return
            }
            for case let fileURL as URL in enumerator {
                guard let values = try? fileURL.resourceValues(forKeys: Set(keys)) else { continue }
                if values.isHidden == true { continue }
                if values.isSymbolicLink == true {
                    if values.isDirectory == true { enumerator.skipDescendants() }
                    continue
                }
                let full = fileURL.standardizedFileURL.path
                guard full.hasPrefix(root.path) else { continue }
                let rel = String(full.dropFirst(root.path.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                if rel.isEmpty { continue }
                if values.isDirectory == true {
                    dirs.append(rel)
                } else {
                    items.append(QueueItem(
                        name: values.name ?? fileURL.lastPathComponent,
                        size: Int64(values.fileSize ?? 0),
                        mimeType: Self.mimeType(for: fileURL),
                        relativePath: rel, bookmarkData: nil))
                }
            }
            items.sort { $0.relativePath < $1.relativePath }
            queue = items
            rootBookmarkData = bookmark
            rootName = root.lastPathComponent
            folderIDs = [:]
            for dir in dirs { folderIDs[dir] = "" }
            queueTitle = "\(root.lastPathComponent) · \(items.count) file"
            driveName = ""
            resetRunState()
            log("Folder dipilih: \(root.lastPathComponent) · \(items.count) file · \(dirs.count) subfolder · total \(ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file))")
            if items.isEmpty { log("Folder kosong — struktur foldernya tetap dibuat di Drive saat Upload.") }
            persistQueue()
        } catch {
            log("Gagal membaca folder: \(error.localizedDescription)")
        }
    }

    private func resetRunState() {
        completedFile = nil
        speedBytesPerSec = 0
        elapsedSeconds = 0
        state = .idle
        lastSpeedSample = nil
    }

    static func mimeType(for url: URL) -> String {
        if let type = UTType(filenameExtension: url.pathExtension),
           let mime = type.preferredMIMEType {
            return mime
        }
        return "application/octet-stream"
    }

    // MARK: Persistence (resume antar peluncuran)

    private var queueURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("mjrcloudflow-queue.json")
    }

    private func persistQueue() {
        let persisted = PersistedQueue(items: queue, rootBookmarkData: rootBookmarkData,
                                       rootName: rootName, folderIDs: folderIDs, folderID: folderID)
        if let data = try? JSONEncoder().encode(persisted) {
            try? data.write(to: queueURL, options: .atomic)
        }
    }

    private func restoreQueue() {
        guard let data = try? Data(contentsOf: queueURL),
              let persisted = try? JSONDecoder().decode(PersistedQueue.self, from: data),
              !persisted.items.isEmpty
        else { return }
        queue = persisted.items.map { item in
            var item = item
            if item.state == .uploading { item.state = .queued }
            return item
        }
        rootBookmarkData = persisted.rootBookmarkData
        rootName = persisted.rootName
        folderIDs = persisted.folderIDs
        folderID = persisted.folderID
        queueTitle = rootName.map { "\($0) · \(queue.count) file" } ?? (queue.count == 1 ? queue[0].name : "\(queue.count) file")
        if queue.contains(where: { $0.state != .done }) {
            state = .paused
            log("Antrean ditemukan: \(queueTitle ?? "") · \(doneCount)/\(queue.count) selesai. Tekan Lanjutkan.")
        }
    }

    // MARK: Control

    func startUpload() {
        guard uploadTask == nil, state != .uploading else { return }
        guard !queue.isEmpty || rootName != nil else { log("Pilih file atau folder dulu."); return }
        state = .uploading
        startedAt = Date()
        liveActivityID = UUID()
        lastSpeedSample = (Date(), uploadedBytes)
        beginBackgroundGrace()
        updateIdleTimer()
        uploadTask = Task { await runQueue() }
    }

    func pauseUpload() {
        uploadTask?.cancel()
        uploadTask = nil
        if state == .uploading { state = .paused }
        for index in queue.indices where queue[index].state == .uploading {
            queue[index].state = .queued
        }
        persistQueue()
        endLiveActivity(finalText: "Jeda")
        updateIdleTimer()
        endBackgroundGrace()
        log("Dijeda di \(ByteCountFormatter.string(fromByteCount: uploadedBytes, countStyle: .file)) / \(ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)). Sesi tersimpan.")
    }

    func cancelUpload() {
        uploadTask?.cancel()
        uploadTask = nil
        queue = []
        queueTitle = nil
        rootBookmarkData = nil
        rootName = nil
        folderIDs = [:]
        speedBytesPerSec = 0
        completedFile = nil
        state = .idle
        try? FileManager.default.removeItem(at: queueURL)
        endLiveActivity(finalText: "Dibatalkan")
        updateIdleTimer()
        endBackgroundGrace()
        log("Antrean dibatalkan dan dihapus.")
    }

    func retryItem(id: UUID) {
        guard let index = queue.firstIndex(where: { $0.id == id }) else { return }
        queue[index].state = .queued
        queue[index].lastError = nil
        queue[index].retryCount += 1
        persistQueue()
        log("Retry: \(queue[index].relativePath.isEmpty ? queue[index].name : queue[index].relativePath)")
        if state != .uploading { startUpload() }
    }

    func retryFailed() {
        for index in queue.indices where queue[index].state == .failed {
            queue[index].state = .queued
            queue[index].lastError = nil
            queue[index].retryCount += 1
        }
        persistQueue()
        log("Retry semua file gagal (\(failedCount) tersisa gagal).")
        if state != .uploading { startUpload() }
    }

    private func updateIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled = keepScreenOn && state == .uploading
    }

    func setKeepScreenOn(_ value: Bool) {
        keepScreenOn = value
        UserDefaults.standard.set(value, forKey: "mjrcloudflow.keepScreenOn")
        updateIdleTimer()
    }

    func setLiveActivityEnabled(_ value: Bool) {
        liveActivityEnabled = value
        UserDefaults.standard.set(value, forKey: "mjrcloudflow.liveActivity")
        if !value { endLiveActivity(finalText: "Live Activity dimatikan") }
    }

    private func beginBackgroundGrace() {
        guard bgTask == .invalid else { return }
        bgTask = UIApplication.shared.beginBackgroundTask(withName: "MJRCloudFlow") { [weak self] in
            Task { @MainActor in self?.endBackgroundGrace() }
        }
    }

    private func endBackgroundGrace() {
        if bgTask != .invalid {
            UIApplication.shared.endBackgroundTask(bgTask)
            bgTask = .invalid
        }
    }

    // MARK: Queue runner (file berbeda paralel, chunk per file sequential)

    private func runQueue() async {
        defer {
            uploadTask = nil
            updateIdleTimer()
            endBackgroundGrace()
        }
        do {
            var token = try await auth.validAccessToken()
            // Akses folder akar selama antrean jalan.
            var rootURL: URL?
            var rootAccessing = false
            if let rootBookmarkData {
                var stale = false
                rootURL = try URL(resolvingBookmarkData: rootBookmarkData, options: .withoutUI,
                                  relativeTo: nil, bookmarkDataIsStale: &stale)
                if stale { throw UploadError.bookmarkStale }
                rootAccessing = rootURL?.startAccessingSecurityScopedResource() ?? false
            }
            defer { if rootAccessing { rootURL?.stopAccessingSecurityScopedResource() } }

            // Struktur folder di Drive dibuat dulu (termasuk folder kosong).
            if let rootName {
                let baseParent = folderID.trimmingCharacters(in: .whitespacesAndNewlines)
                let rootID = try await ensureDriveFolder(name: rootName,
                                                         parentID: baseParent.isEmpty ? nil : baseParent,
                                                         token: &token)
                folderIDs[""] = rootID
                for rel in folderIDs.keys.filter({ !$0.isEmpty }).sorted() {
                    _ = try await driveFolderID(forRelativeDir: rel, token: &token)
                }
                persistQueue()
                log("Struktur folder siap di Drive: \(rootName)")
            }

            startLiveActivity()
            await withTaskGroup(of: Void.self) { @MainActor group in
                var running = 0
                while true {
                    while running < maxConcurrentFiles,
                          let itemID = claimNextQueued() {
                        running += 1
                        group.addTask { [weak self] in
                            await self?.uploadItem(id: itemID, rootURL: rootURL)
                        }
                    }
                    if running == 0 { break }
                    _ = await group.next()
                    running -= 1
                    if Task.isCancelled { group.cancelAll(); break }
                }
            }
            try Task.checkCancellation()

            persistQueue()
            if hasFailed {
                state = .failed("\(failedCount) file gagal — tekan Retry.")
                endLiveActivity(finalText: "Ada file gagal")
                log("SELESAI DENGAN GAGAL: \(doneCount)/\(queue.count) berhasil, \(failedCount) gagal. Retry per file atau Retry Semua.")
            } else {
                state = .done
                try? FileManager.default.removeItem(at: queueURL)
                endLiveActivity(finalText: "Selesai")
                log("SELESAI: \(queueTitle ?? "") · \(doneCount) file · \(ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file))")
            }
        } catch is CancellationError {
            if state == .uploading { state = .paused }
            for index in queue.indices where queue[index].state == .uploading {
                queue[index].state = .queued
            }
            persistQueue()
            endLiveActivity(finalText: "Jeda")
            log("Upload dijeda.")
        } catch {
            state = .failed(error.localizedDescription)
            persistQueue()
            endLiveActivity(finalText: "Gagal")
            log("GAGAL: \(error.localizedDescription)")
        }
    }

    /// Ambil satu item antrean berikutnya dan tandai uploading.
    /// Method @MainActor terpisah — fungsi lokal di dalam closure
    /// withTaskGroup kehilangan isolasi aktor (error compile run #10).
    private func claimNextQueued() -> UUID? {
        guard let index = queue.indices.first(where: { queue[$0].state == .queued }) else { return nil }
        queue[index].state = .uploading
        return queue[index].id
    }

    private func uploadItem(id: UUID, rootURL: URL?) async {
        guard let index = queue.firstIndex(where: { $0.id == id }) else { return }
        do {
            var token = try await auth.validAccessToken()
            let item = queue[index]
            let source = try resolveSource(item: item, rootURL: rootURL)
            let accessing = item.bookmarkData != nil ? source.startAccessingSecurityScopedResource() : false
            defer { if accessing { source.stopAccessingSecurityScopedResource() } }

            // Folder tujuan di Drive.
            var parentID: String?
            if rootName != nil {
                let dir = (item.relativePath as NSString).deletingLastPathComponent
                parentID = try await driveFolderID(forRelativeDir: dir, token: &token)
            } else {
                let folder = folderID.trimmingCharacters(in: .whitespacesAndNewlines)
                parentID = folder.isEmpty ? nil : folder
            }

            // File 0 byte: buat metadata saja.
            if item.size == 0 {
                let file = try await createEmptyFile(item: item, parentID: parentID, token: &token)
                markDone(id: id, file: file)
                return
            }

            var sessionURI = item.sessionURI.flatMap(URL.init(string:))
            var confirmed = item.uploadedBytes
            if let existing = sessionURI {
                log("Melanjutkan \(item.name) — probe byte terkonfirmasi…")
                do {
                    let probed = try await queryStatus(sessionURI: existing, token: token, total: item.size)
                    if let probed {
                        confirmed = probed
                        if probed >= item.size {
                            markDone(id: id, file: completedFile)
                            return
                        }
                    }
                } catch UploadError.sessionExpired {
                    log("Sesi \(item.name) kedaluwarsa — buka sesi baru.")
                    sessionURI = nil
                    confirmed = 0
                }
            }
            if sessionURI == nil {
                sessionURI = try await startSession(token: token, item: item, parentID: parentID)
                confirmed = 0
            }
            updateItem(id: id) {
                $0.sessionURI = sessionURI?.absoluteString
                $0.uploadedBytes = confirmed
            }
            persistQueue()

            let chunk = Self.chunkSize(forFileSize: item.size, segments: segmentCount)
            var stall = 0
            while confirmed < item.size {
                try Task.checkCancellation()
                var length = min(chunk, item.size - confirmed)
                if confirmed + length < item.size {
                    length = (length / 262_144) * 262_144
                    if length <= 0 { length = 262_144 }
                }
                let end = confirmed + length - 1
                let slice = try await makeSliceFile(source: source, offset: confirmed, length: length, tag: "\(id.uuidString)-\(confirmed)")
                let result: ChunkResult
                do {
                    result = try await putChunkWithRetry(sessionURI: sessionURI!, slice: slice,
                                                         start: confirmed, end: end, total: item.size, token: &token)
                } catch {
                    try? FileManager.default.removeItem(at: slice)
                    throw error
                }
                try? FileManager.default.removeItem(at: slice)
                if let file = result.file {
                    markDone(id: id, file: file)
                    return
                }
                if let rangeEnd = result.rangeEnd, rangeEnd + 1 > confirmed {
                    confirmed = rangeEnd + 1
                    stall = 0
                } else {
                    stall += 1
                }
                updateItem(id: id) { $0.uploadedBytes = confirmed }
                sampleSpeed()
                persistQueue()
                updateLiveActivity()
                if stall > 5 { throw UploadError.stalled }
            }
            markDone(id: id, file: completedFile)
        } catch is CancellationError {
            updateItem(id: id) { if $0.state == .uploading { $0.state = .queued } }
            persistQueue()
        } catch {
            updateItem(id: id) {
                $0.state = .failed
                $0.lastError = error.localizedDescription
            }
            persistQueue()
            log("GAGAL \(queue.first(where: { $0.id == id })?.name ?? ""): \(error.localizedDescription)")
        }
    }

    private func updateItem(id: UUID, _ mutate: (inout QueueItem) -> Void) {
        guard let index = queue.firstIndex(where: { $0.id == id }) else { return }
        mutate(&queue[index])
    }

    private func markDone(id: UUID, file: DriveFileInfo?) {
        updateItem(id: id) {
            $0.state = .done
            $0.uploadedBytes = $0.size
            $0.sessionURI = nil
            $0.lastError = nil
            if let file { $0.driveFileID = file.id }
        }
        if let file { completedFile = file }
        sampleSpeed()
        persistQueue()
        updateLiveActivity()
        if let item = queue.first(where: { $0.id == id }) {
            log("Selesai: \(item.relativePath.isEmpty ? item.name : item.relativePath)")
        }
    }

    private func sampleSpeed() {
        let now = Date()
        if let last = lastSpeedSample {
            let dt = now.timeIntervalSince(last.date)
            if dt >= 1 {
                let instant = Double(max(0, uploadedBytes - last.bytes)) / dt
                speedBytesPerSec = speedBytesPerSec > 0 ? speedBytesPerSec * 0.7 + instant * 0.3 : instant
                lastSpeedSample = (now, uploadedBytes)
            }
        } else {
            lastSpeedSample = (now, uploadedBytes)
        }
        if let startedAt { elapsedSeconds = Int(now.timeIntervalSince(startedAt)) }
    }

    private func resolveSource(item: QueueItem, rootURL: URL?) throws -> URL {
        if let bookmark = item.bookmarkData {
            var stale = false
            let url = try URL(resolvingBookmarkData: bookmark, options: .withoutUI, relativeTo: nil, bookmarkDataIsStale: &stale)
            if stale { throw UploadError.bookmarkStale }
            return url
        }
        guard let rootURL else { throw UploadError.bookmarkStale }
        return rootURL.appendingPathComponent(item.relativePath)
    }

    // MARK: Drive folders

    private func driveFolderID(forRelativeDir dir: String, token: inout String) async throws -> String {
        if let cached = folderIDs[dir], !cached.isEmpty { return cached }
        let parentDir = (dir as NSString).deletingLastPathComponent
        let parentID: String?
        if dir.isEmpty {
            parentID = nil
        } else if parentDir.isEmpty {
            parentID = folderIDs[""]
        } else {
            parentID = try await driveFolderID(forRelativeDir: parentDir, token: &token)
        }
        let name = dir.isEmpty ? (rootName ?? "Folder") : (dir as NSString).lastPathComponent
        let id = try await ensureDriveFolder(name: name, parentID: parentID, token: &token)
        folderIDs[dir] = id
        persistQueue()
        return id
    }

    private func ensureDriveFolder(name: String, parentID: String?, token: inout String) async throws -> String {
        // Cek dulu (scope drive.file hanya melihat buatan app ini).
        let escaped = name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'")
        var query = "name = '\(escaped)' and mimeType = 'application/vnd.google-apps.folder' and trashed = false"
        if let parentID { query += " and '\(parentID)' in parents" }
        var comps = URLComponents(string: "https://www.googleapis.com/drive/v3/files")!
        comps.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "fields", value: "files(id,name)"),
            URLQueryItem(name: "spaces", value: "drive"),
        ]
        var req = URLRequest(url: comps.url!)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, resp) = try await Self.session.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode == 401 {
            token = try await auth.validAccessToken(forceRefresh: true)
            return try await ensureDriveFolder(name: name, parentID: parentID, token: &token)
        }
        struct ListResponse: Decodable { var files: [DriveFileInfo]? }
        if let list = try? JSONDecoder().decode(ListResponse.self, from: data),
           let existing = list.files?.first {
            return existing.id
        }
        var create = URLRequest(url: URL(string: "https://www.googleapis.com/drive/v3/files?fields=id,name")!)
        create.httpMethod = "POST"
        create.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        create.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        var metadata: [String: Any] = ["name": name, "mimeType": "application/vnd.google-apps.folder"]
        if let parentID { metadata["parents"] = [parentID] }
        create.httpBody = try JSONSerialization.data(withJSONObject: metadata)
        let (createData, createResp) = try await Self.session.data(for: create)
        guard let http = createResp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let file = try? JSONDecoder().decode(DriveFileInfo.self, from: createData)
        else {
            throw UploadError.http((createResp as? HTTPURLResponse)?.statusCode ?? 0,
                                   "Folder Drive gagal dibuat: \(name)")
        }
        return file.id
    }

    private func createEmptyFile(item: QueueItem, parentID: String?, token: inout String) async throws -> DriveFileInfo {
        var req = URLRequest(url: URL(string: "https://www.googleapis.com/drive/v3/files?fields=id,name")!)
        req.httpMethod = "POST"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        var metadata: [String: Any] = ["name": item.name, "mimeType": item.mimeType]
        if let parentID { metadata["parents"] = [parentID] }
        req.httpBody = try JSONSerialization.data(withJSONObject: metadata)
        let (data, resp) = try await Self.session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let file = try? JSONDecoder().decode(DriveFileInfo.self, from: data)
        else {
            throw UploadError.http((resp as? HTTPURLResponse)?.statusCode ?? 0, "File kosong gagal dibuat: \(item.name)")
        }
        return file
    }

    // MARK: Drive upload API

    private func startSession(token: String, item: QueueItem, parentID: String?) async throws -> URL {
        var req = URLRequest(url: URL(string: "https://www.googleapis.com/upload/drive/v3/files?uploadType=resumable")!)
        req.httpMethod = "POST"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        req.setValue(item.mimeType, forHTTPHeaderField: "X-Upload-Content-Type")
        req.setValue("\(item.size)", forHTTPHeaderField: "X-Upload-Content-Length")
        let name = (queue.count == 1 && rootName == nil && !driveName.isEmpty) ? driveName : item.name
        var metadata: [String: Any] = ["name": name, "mimeType": item.mimeType]
        if let parentID { metadata["parents"] = [parentID] }
        req.httpBody = try JSONSerialization.data(withJSONObject: metadata)
        let (_, resp) = try await Self.session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let location = http.value(forHTTPHeaderField: "Location"),
              let uri = URL(string: location)
        else {
            throw UploadError.http((resp as? HTTPURLResponse)?.statusCode ?? 0, "Sesi resumable tidak dibuka untuk \(item.name).")
        }
        return uri
    }

    private func queryStatus(sessionURI: URL, token: String, total: Int64) async throws -> Int64? {
        var req = URLRequest(url: sessionURI)
        req.httpMethod = "PUT"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("bytes */\(total)", forHTTPHeaderField: "Content-Range")
        req.setValue("0", forHTTPHeaderField: "Content-Length")
        req.httpBody = Data()
        let (data, resp) = try await Self.session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { return nil }
        if (200..<300).contains(http.statusCode) {
            if let file = try? JSONDecoder().decode(DriveFileInfo.self, from: data) {
                completedFile = file
            }
            return total
        }
        if http.statusCode == 404 || http.statusCode == 410 { throw UploadError.sessionExpired }
        if http.statusCode == 308, let range = http.value(forHTTPHeaderField: "Range") {
            return Self.rangeEnd(from: range).map { $0 + 1 }
        }
        return 0
    }

    private struct ChunkResult {
        var rangeEnd: Int64?
        var file: DriveFileInfo?
    }

    private func putChunkWithRetry(sessionURI: URL, slice: URL, start: Int64, end: Int64, total: Int64, token: inout String) async throws -> ChunkResult {
        var lastError: Error?
        var refreshed = false
        for attempt in 0..<7 {
            try Task.checkCancellation()
            if attempt > 0 {
                // Exponential backoff + jitter, cap 60 detik (Gemini).
                let base = min(60.0, pow(2.0, Double(attempt - 1)))
                let delay = Double.random(in: 0...base)
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
            var req = URLRequest(url: sessionURI)
            req.httpMethod = "PUT"
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            req.setValue("bytes \(start)-\(end)/\(total)", forHTTPHeaderField: "Content-Range")
            do {
                let (data, resp) = try await Self.session.upload(for: req, fromFile: slice)
                guard let http = resp as? HTTPURLResponse else { throw UploadError.http(0, "Tidak ada respons") }
                switch http.statusCode {
                case 200, 201:
                    let file = try? JSONDecoder().decode(DriveFileInfo.self, from: data)
                    return ChunkResult(rangeEnd: end, file: file)
                case 308:
                    let rangeEnd = http.value(forHTTPHeaderField: "Range").flatMap(Self.rangeEnd(from:))
                    return ChunkResult(rangeEnd: rangeEnd, file: nil)
                case 401 where !refreshed:
                    refreshed = true
                    token = try await auth.validAccessToken(forceRefresh: true)
                    lastError = UploadError.http(401, "Token diperbarui, chunk diulang.")
                case 403, 408, 429, 500, 502, 503, 504:
                    // 403 di sini umumnya rateLimitExceeded — retry backoff.
                    lastError = UploadError.http(http.statusCode, String(data: data, encoding: .utf8) ?? "")
                default:
                    throw UploadError.http(http.statusCode, String(data: data, encoding: .utf8) ?? "")
                }
            } catch let error as UploadError {
                throw error
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
            }
        }
        throw lastError ?? UploadError.http(0, "Chunk gagal setelah 7 percobaan.")
    }

    private static func rangeEnd(from header: String) -> Int64? {
        let parts = header.split(separator: "-")
        guard parts.count == 2, let end = Int64(parts[1].trimmingCharacters(in: .whitespaces)) else { return nil }
        return end
    }

    // MARK: Slice file (tanpa memuat chunk ke memori)

    private func makeSliceFile(source: URL, offset: Int64, length: Int64, tag: String) async throws -> URL {
        try await Task.detached(priority: .userInitiated) { () throws -> URL in
            let dest = FileManager.default.temporaryDirectory.appendingPathComponent("cf-slice-\(tag).bin")
            try? FileManager.default.removeItem(at: dest)
            FileManager.default.createFile(atPath: dest.path, contents: nil)
            let reader = try FileHandle(forReadingFrom: source)
            defer { try? reader.close() }
            try reader.seek(toOffset: UInt64(offset))
            let writer = try FileHandle(forWritingTo: dest)
            defer { try? writer.close() }
            var remaining = length
            while remaining > 0 {
                let step = min(remaining, 1_048_576)
                guard let data = try reader.read(upToCount: Int(step)), !data.isEmpty else { break }
                try writer.write(contentsOf: data)
                remaining -= Int64(data.count)
            }
            return dest
        }.value
    }

    // MARK: Live Activity

    private var liveTitle: String { queueTitle ?? driveName }

    private func startLiveActivity() {
        guard liveActivityEnabled, !queue.isEmpty else { return }
        UploadLiveActivityCenter.shared.start(
            id: liveActivityID ?? UUID(), fileName: liveTitle,
            uploaded: uploadedBytes, total: totalBytes,
            segmentIndex: currentSegmentIndex, segmentCount: segmentCount,
            speed: speedBytesPerSec, stateText: "Mengunggah")
    }

    private func updateLiveActivity() {
        guard liveActivityEnabled, !queue.isEmpty else { return }
        UploadLiveActivityCenter.shared.update(
            fileName: liveTitle, uploaded: uploadedBytes, total: totalBytes,
            segmentIndex: currentSegmentIndex, segmentCount: segmentCount,
            speed: speedBytesPerSec, stateText: "Mengunggah")
    }

    private func endLiveActivity(finalText: String) {
        guard !queue.isEmpty else { return }
        UploadLiveActivityCenter.shared.end(
            fileName: liveTitle, uploaded: uploadedBytes, total: totalBytes,
            segmentIndex: currentSegmentIndex, segmentCount: segmentCount,
            speed: speedBytesPerSec, stateText: finalText)
    }
}
