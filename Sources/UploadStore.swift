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

private struct Checkpoint: Codable {
    var fileName: String
    var totalBytes: Int64
    var uploadedBytes: Int64
    var sessionURI: String
    var segmentCount: Int
    var driveName: String
    var folderID: String
    var bookmarkData: Data
    var mimeType: String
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

/// Mesin upload Drive: SATU sesi resumable, chunk SEQUENTIAL.
///
/// Fakta API yang menentukan desain ini (Google Drive API, "Upload file
/// data"): chunk dikirim berurutan dengan `Content-Range`, server
/// menjawab 308 + header `Range` untuk byte yang sudah diterima, dan
/// chunk perantara HARUS kelipatan 256 KB. Tidak ada compose / multipart
/// paralel seperti S3 — 60 PUT paralel ke satu sesi yang sama akan
/// ditolak / tidak terkonfirmasi, jadi "60 segmen" di sini berarti
/// 60 chunk berurutan yang bisa dijeda dan dilanjutkan per chunk, bukan
/// 60 koneksi bersamaan. Kecepatan datang dari chunk besar, resume
/// per chunk, dan sesi foreground (bukan dari paralelisme semu).
@MainActor
final class UploadStore: ObservableObject {
    @Published var selected: SelectedFile?
    @Published var state: UploadState = .idle
    @Published var uploadedBytes: Int64 = 0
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

    private let auth: DriveAuth
    private var uploadTask: Task<Void, Never>?
    private var sessionURI: URL?
    private var accessingURL: URL?
    private var bgTask: UIBackgroundTaskIdentifier = .invalid
    private var startedAt: Date?
    private var liveActivityID: UUID?

    var isUploading: Bool { state == .uploading }
    var hasCheckpoint: Bool { sessionURI != nil && uploadedBytes > 0 && uploadedBytes < totalBytes }

    var totalBytes: Int64 { selected?.size ?? 0 }

    var chunkSize: Int64 {
        guard totalBytes > 0 else { return 0 }
        let raw = (totalBytes + Int64(segmentCount) - 1) / Int64(segmentCount)
        let unit: Int64 = 262_144
        return ((raw + unit - 1) / unit) * unit
    }

    var currentSegmentIndex: Int {
        guard chunkSize > 0, totalBytes > 0 else { return 0 }
        return min(Int(uploadedBytes / chunkSize), segmentCount - 1)
    }

    var progress: Double {
        guard totalBytes > 0 else { return 0 }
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
        restoreCheckpoint()
    }

    // MARK: Log

    func log(_ message: String) {
        let time = Self.timeFormatter.string(from: Date())
        logLines.append("[\(time)] \(message)")
        if logLines.count > 40 { logLines.removeFirst(logLines.count - 40) }
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    // MARK: File picking

    func handlePicked(url: URL) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        do {
            let values = try url.resourceValues(forKeys: [.nameKey, .fileSizeKey])
            let name = values.name ?? url.lastPathComponent
            let size = Int64(values.fileSize ?? 0)
            if size == 0 {
                if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
                   let num = attrs[.size] as? NSNumber, num.int64Value > 0 {
                    let bookmark = try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
                    select(name: name, size: num.int64Value, bookmark: bookmark, url: url)
                    return
                }
                log("File kosong atau ukurannya tidak terbaca: \(name)")
                return
            }
            let bookmark = try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
            select(name: name, size: size, bookmark: bookmark, url: url)
        } catch {
            log("Gagal membaca file: \(error.localizedDescription)")
        }
    }

    private func select(name: String, size: Int64, bookmark: Data, url: URL) {
        selected = SelectedFile(name: name, size: size, mimeType: Self.mimeType(for: url), bookmarkData: bookmark)
        driveName = name
        uploadedBytes = 0
        sessionURI = nil
        completedFile = nil
        speedBytesPerSec = 0
        elapsedSeconds = 0
        state = .idle
        deleteCheckpointFile()
        log("File dipilih: \(name) (\(ByteCountFormatter.string(fromByteCount: size, countStyle: .file)))")
        log("Segmen: \(segmentCount) · ukuran chunk ±\(ByteCountFormatter.string(fromByteCount: chunkSize, countStyle: .file))")
    }

    static func mimeType(for url: URL) -> String {
        if let type = UTType(filenameExtension: url.pathExtension),
           let mime = type.preferredMIMEType {
            return mime
        }
        return "application/octet-stream"
    }

    // MARK: Checkpoint (resume antar peluncuran)

    private var checkpointURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("mjrcloudflow-checkpoint.json")
    }

    private func saveCheckpoint() {
        guard let selected, let sessionURI else { return }
        let cp = Checkpoint(
            fileName: selected.name, totalBytes: selected.size, uploadedBytes: uploadedBytes,
            sessionURI: sessionURI.absoluteString, segmentCount: segmentCount,
            driveName: driveName, folderID: folderID,
            bookmarkData: selected.bookmarkData, mimeType: selected.mimeType)
        do {
            let data = try JSONEncoder().encode(cp)
            try data.write(to: checkpointURL, options: .atomic)
        } catch {
            log("Checkpoint gagal disimpan: \(error.localizedDescription)")
        }
    }

    private func deleteCheckpointFile() {
        try? FileManager.default.removeItem(at: checkpointURL)
    }

    private func restoreCheckpoint() {
        guard let data = try? Data(contentsOf: checkpointURL),
              let cp = try? JSONDecoder().decode(Checkpoint.self, from: data),
              cp.uploadedBytes > 0, cp.uploadedBytes < cp.totalBytes
        else { return }
        selected = SelectedFile(name: cp.fileName, size: cp.totalBytes, mimeType: cp.mimeType, bookmarkData: cp.bookmarkData)
        driveName = cp.driveName
        folderID = cp.folderID
        segmentCount = cp.segmentCount
        uploadedBytes = cp.uploadedBytes
        sessionURI = URL(string: cp.sessionURI)
        state = .paused
        log("Checkpoint ditemukan: \(cp.fileName) sudah \(ByteCountFormatter.string(fromByteCount: cp.uploadedBytes, countStyle: .file)) / \(ByteCountFormatter.string(fromByteCount: cp.totalBytes, countStyle: .file)). Tekan Lanjutkan.")
    }

    // MARK: Control

    func startUpload() {
        guard uploadTask == nil, state != .uploading else { return }
        guard selected != nil else { log("Pilih file dulu."); return }
        state = .uploading
        startedAt = Date()
        liveActivityID = UUID()
        beginBackgroundGrace()
        updateIdleTimer()
        uploadTask = Task { await runUpload() }
    }

    func pauseUpload() {
        uploadTask?.cancel()
        uploadTask = nil
        if state == .uploading { state = .paused }
        saveCheckpoint()
        endLiveActivity(finalText: "Jeda")
        updateIdleTimer()
        endBackgroundGrace()
        log("Dijeda di \(ByteCountFormatter.string(fromByteCount: uploadedBytes, countStyle: .file)). Sesi tersimpan, bisa dilanjutkan.")
    }

    func cancelUpload() {
        uploadTask?.cancel()
        uploadTask = nil
        sessionURI = nil
        uploadedBytes = 0
        speedBytesPerSec = 0
        completedFile = nil
        state = .idle
        deleteCheckpointFile()
        endLiveActivity(finalText: "Dibatalkan")
        updateIdleTimer()
        endBackgroundGrace()
        log("Upload dibatalkan. Sesi dihapus — mulai dari awal kalau di-upload lagi.")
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

    // MARK: Upload loop

    private func runUpload() async {
        defer {
            uploadTask = nil
            updateIdleTimer()
            endBackgroundGrace()
        }
        do {
            guard let selected else { throw UploadError.noFile }
            guard selected.size > 0 else { throw UploadError.emptyFile }
            let token = try await auth.validAccessToken()
            let source = try resolveSource(selected)
            let accessing = source.startAccessingSecurityScopedResource()
            accessingURL = accessing ? source : nil
            defer {
                if let url = accessingURL { url.stopAccessingSecurityScopedResource() }
                accessingURL = nil
            }

            if sessionURI == nil {
                log("Membuka sesi resumable Drive…")
                sessionURI = try await startSession(token: token, selected: selected)
                saveCheckpoint()
                log("Sesi dibuka. Chunk perantara kelipatan 256 KB, berurutan.")
            } else {
                log("Melanjutkan sesi — menanyakan byte yang sudah diterima server…")
                let confirmed = try await queryStatus(token: token, total: selected.size)
                if let confirmed {
                    uploadedBytes = confirmed
                    saveCheckpoint()
                    log("Server sudah menerima \(ByteCountFormatter.string(fromByteCount: confirmed, countStyle: .file)).")
                }
            }

            startLiveActivity()
            var stall = 0
            var currentToken = token
            while uploadedBytes < selected.size {
                try Task.checkCancellation()
                let start = uploadedBytes
                var length = min(chunkSize, selected.size - start)
                if start + length < selected.size {
                    length = (length / 262_144) * 262_144
                    if length <= 0 { length = 262_144 }
                }
                let end = start + length - 1
                let segNo = currentSegmentIndex + 1
                log("Segmen \(segNo)/\(segmentCount): byte \(start)–\(end)")
                let sliceStart = Date()
                let slice = try await makeSliceFile(source: source, offset: start, length: length, index: segNo)
                defer { try? FileManager.default.removeItem(at: slice) }
                let result = try await putChunkWithRetry(sessionURI: sessionURI!, slice: slice, start: start, end: end, total: selected.size, token: &currentToken)
                try? FileManager.default.removeItem(at: slice)
                if let file = result.file {
                    uploadedBytes = selected.size
                    completedFile = file
                    break
                }
                if let confirmedEnd = result.rangeEnd {
                    let confirmed = confirmedEnd + 1
                    if confirmed > uploadedBytes {
                        let dt = max(0.001, Date().timeIntervalSince(sliceStart))
                        let instant = Double(confirmed - uploadedBytes) / dt
                        speedBytesPerSec = speedBytesPerSec > 0 ? speedBytesPerSec * 0.7 + instant * 0.3 : instant
                        uploadedBytes = confirmed
                        stall = 0
                    } else {
                        stall += 1
                    }
                } else {
                    stall += 1
                }
                if let startedAt { elapsedSeconds = Int(Date().timeIntervalSince(startedAt)) }
                saveCheckpoint()
                updateLiveActivity()
                if stall > 5 { throw UploadError.stalled }
            }

            state = .done
            deleteCheckpointFile()
            endLiveActivity(finalText: "Selesai")
            log("SELESAI: \(driveName) (\(ByteCountFormatter.string(fromByteCount: selected.size, countStyle: .file)))")
            if let file = completedFile {
                log("Drive file ID: \(file.id)")
            }
        } catch is CancellationError {
            // Batal: state sudah .idle (cancelUpload) -> jangan simpan
            // checkpoint lagi. Jeda: state .paused -> simpan.
            if state == .uploading { state = .paused }
            if state == .paused { saveCheckpoint() }
            endLiveActivity(finalText: "Jeda")
            log("Upload dijeda.")
        } catch {
            state = .failed(error.localizedDescription)
            endLiveActivity(finalText: "Gagal")
            log("GAGAL: \(error.localizedDescription)")
        }
    }

    private func resolveSource(_ selected: SelectedFile) throws -> URL {
        var stale = false
        let url = try URL(resolvingBookmarkData: selected.bookmarkData, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale)
        if stale { throw UploadError.bookmarkStale }
        return url
    }

    // MARK: Drive API

    private func startSession(token: String, selected: SelectedFile) async throws -> URL {
        var req = URLRequest(url: URL(string: "https://www.googleapis.com/upload/drive/v3/files?uploadType=resumable")!)
        req.httpMethod = "POST"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        req.setValue(selected.mimeType, forHTTPHeaderField: "X-Upload-Content-Type")
        req.setValue("\(selected.size)", forHTTPHeaderField: "X-Upload-Content-Length")
        var metadata: [String: Any] = ["name": driveName.isEmpty ? selected.name : driveName, "mimeType": selected.mimeType]
        let folder = folderID.trimmingCharacters(in: .whitespacesAndNewlines)
        if !folder.isEmpty { metadata["parents"] = [folder] }
        req.httpBody = try JSONSerialization.data(withJSONObject: metadata)
        let (_, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let location = http.value(forHTTPHeaderField: "Location"),
              let uri = URL(string: location)
        else {
            throw UploadError.http((resp as? HTTPURLResponse)?.statusCode ?? 0, "Sesi resumable tidak dibuka.")
        }
        return uri
    }

    /// Tanya server: berapa byte yang sudah diterima? 308 + Range, atau
    /// 200/201 kalau ternyata sudah selesai. 404 = sesi kedaluwarsa.
    private func queryStatus(token: String, total: Int64) async throws -> Int64? {
        guard let sessionURI else { return nil }
        var req = URLRequest(url: sessionURI)
        req.httpMethod = "PUT"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("bytes */\(total)", forHTTPHeaderField: "Content-Range")
        req.setValue("0", forHTTPHeaderField: "Content-Length")
        req.httpBody = Data()
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse else { return nil }
        if (200..<300).contains(http.statusCode) {
            if let file = try? JSONDecoder().decode(DriveFileInfo.self, from: data) {
                completedFile = file
            }
            return total
        }
        if http.statusCode == 404 { throw UploadError.sessionExpired }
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
        for attempt in 0..<5 {
            try Task.checkCancellation()
            if attempt > 0 {
                let delay = UInt64(min(8, 1 << (attempt - 1))) * 1_000_000_000
                try await Task.sleep(nanoseconds: delay)
            }
            var req = URLRequest(url: sessionURI)
            req.httpMethod = "PUT"
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            req.setValue("bytes \(start)-\(end)/\(total)", forHTTPHeaderField: "Content-Range")
            do {
                let (data, resp) = try await URLSession.shared.upload(for: req, fromFile: slice)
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
                case 429, 500, 502, 503, 504:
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
        throw lastError ?? UploadError.http(0, "Chunk gagal setelah 5 percobaan.")
    }

    private static func rangeEnd(from header: String) -> Int64? {
        // "bytes=0-524287" -> 524287
        let parts = header.split(separator: "-")
        guard parts.count == 2, let end = Int64(parts[1].trimmingCharacters(in: .whitespaces)) else { return nil }
        return end
    }

    // MARK: Slice file (tanpa memuat chunk ke memori)

    private func makeSliceFile(source: URL, offset: Int64, length: Int64, index: Int) async throws -> URL {
        try await Task.detached(priority: .userInitiated) { () throws -> URL in
            let dest = FileManager.default.temporaryDirectory.appendingPathComponent("cf-slice-\(index).bin")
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

    private func startLiveActivity() {
        guard liveActivityEnabled, let selected else { return }
        UploadLiveActivityCenter.shared.start(
            id: liveActivityID ?? UUID(),
            fileName: driveName.isEmpty ? selected.name : driveName,
            uploaded: uploadedBytes, total: selected.size,
            segmentIndex: currentSegmentIndex, segmentCount: segmentCount,
            speed: speedBytesPerSec, stateText: "Mengunggah")
    }

    private func updateLiveActivity() {
        guard liveActivityEnabled, let selected else { return }
        UploadLiveActivityCenter.shared.update(
            fileName: driveName.isEmpty ? selected.name : driveName,
            uploaded: uploadedBytes, total: selected.size,
            segmentIndex: currentSegmentIndex, segmentCount: segmentCount,
            speed: speedBytesPerSec, stateText: "Mengunggah")
    }

    private func endLiveActivity(finalText: String) {
        guard let selected else { return }
        UploadLiveActivityCenter.shared.end(
            fileName: driveName.isEmpty ? selected.name : driveName,
            uploaded: uploadedBytes, total: selected.size,
            segmentIndex: currentSegmentIndex, segmentCount: segmentCount,
            speed: speedBytesPerSec, stateText: finalText)
    }
}
