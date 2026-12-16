#if !targetEnvironment(macCatalyst)
import ActivityKit
import Foundation

/// Atribut Live Activity upload Drive (Dynamic Island + Lock Screen).
/// File ini dipakai dua target: app utama dan widget extension, jadi
/// hanya ActivityKit/Foundation, semua properti + init `public`.
@available(iOS 16.1, *)
public struct UploadActivityAttributes: ActivityAttributes {

    public struct ContentState: Codable, Hashable {
        public var fileName: String
        public var uploadedBytes: Int64
        public var totalBytes: Int64
        public var progress: Double
        public var stateText: String
        public var speedBytesPerSec: Double
        public var segmentIndex: Int
        public var segmentCount: Int

        public init(
            fileName: String,
            uploadedBytes: Int64,
            totalBytes: Int64,
            progress: Double,
            stateText: String,
            speedBytesPerSec: Double,
            segmentIndex: Int,
            segmentCount: Int
        ) {
            self.fileName = fileName
            self.uploadedBytes = uploadedBytes
            self.totalBytes = totalBytes
            self.progress = progress
            self.stateText = stateText
            self.speedBytesPerSec = speedBytesPerSec
            self.segmentIndex = segmentIndex
            self.segmentCount = segmentCount
        }

        public var percentText: String { "\(Int((progress * 100).rounded()))%" }

        public var displayFileName: String { fileName }

        public var speedText: String {
            guard speedBytesPerSec > 0 else { return "—" }
            let speed = ByteCountFormatter.string(fromByteCount: Int64(speedBytesPerSec), countStyle: .file)
            return "\(speed)/dtk"
        }

        public var sizeText: String {
            let up = ByteCountFormatter.string(fromByteCount: uploadedBytes, countStyle: .file)
            guard totalBytes > 0 else { return up }
            let total = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
            return "\(up) / \(total)"
        }

        public var etaText: String {
            guard totalBytes > 0, speedBytesPerSec > 0 else { return "Sisa —" }
            let seconds = Int((Double(max(0, totalBytes - uploadedBytes)) / speedBytesPerSec).rounded())
            if seconds >= 3600 { return "Sisa ± \(seconds / 3600) j \((seconds % 3600) / 60) m" }
            if seconds >= 60 { return "Sisa ± \(seconds / 60) m" }
            return "Sisa ± \(seconds) dtk"
        }

        public var detailText: String {
            var parts = [stateText, sizeText]
            if speedBytesPerSec > 0 { parts.append(speedText) }
            if segmentCount > 0 { parts.append("Segmen \(segmentIndex + 1)/\(segmentCount)") }
            return parts.joined(separator: " · ")
        }
    }

    public var uploadID: UUID

    public init(uploadID: UUID) {
        self.uploadID = uploadID
    }
}

#endif
