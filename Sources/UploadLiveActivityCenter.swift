import ActivityKit
import Foundation

/// Pengendali Live Activity dari app utama: satu activity per upload.
/// Gagal memulai / memperbarui Live Activity TIDAK mengganggu upload.
final class UploadLiveActivityCenter {
    static let shared = UploadLiveActivityCenter()
    private init() {}

    private var lastUpdate = Date.distantPast

    @available(iOS 16.1, *)
    private func makeState(fileName: String, uploaded: Int64, total: Int64, segmentIndex: Int, segmentCount: Int, speed: Double, stateText: String) -> UploadActivityAttributes.ContentState {
        UploadActivityAttributes.ContentState(
            fileName: fileName,
            uploadedBytes: uploaded,
            totalBytes: total,
            progress: total > 0 ? min(1, Double(uploaded) / Double(total)) : 0,
            stateText: stateText,
            speedBytesPerSec: speed,
            segmentIndex: segmentIndex,
            segmentCount: segmentCount)
    }

    func start(id: UUID, fileName: String, uploaded: Int64, total: Int64, segmentIndex: Int, segmentCount: Int, speed: Double, stateText: String) {
        guard #available(iOS 16.1, *) else { return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let attributes = UploadActivityAttributes(uploadID: id)
        let state = makeState(fileName: fileName, uploaded: uploaded, total: total, segmentIndex: segmentIndex, segmentCount: segmentCount, speed: speed, stateText: stateText)
        do {
            let activity = try Activity.request(attributes: attributes, content: .init(state: state, staleDate: nil))
            _ = activity
            lastUpdate = Date()
        } catch {
            // Live Activity gagal: upload tetap jalan.
        }
    }

    func update(fileName: String, uploaded: Int64, total: Int64, segmentIndex: Int, segmentCount: Int, speed: Double, stateText: String) {
        guard #available(iOS 16.1, *) else { return }
        // Throttle: ActivityKit membatasi frekuensi update.
        guard Date().timeIntervalSince(lastUpdate) >= 1.0 else { return }
        lastUpdate = Date()
        let state = makeState(fileName: fileName, uploaded: uploaded, total: total, segmentIndex: segmentIndex, segmentCount: segmentCount, speed: speed, stateText: stateText)
        Task {
            for activity in Activity<UploadActivityAttributes>.activities {
                await activity.update(.init(state: state, staleDate: nil))
            }
        }
    }

    func end(fileName: String, uploaded: Int64, total: Int64, segmentIndex: Int, segmentCount: Int, speed: Double, stateText: String) {
        guard #available(iOS 16.1, *) else { return }
        let state = makeState(fileName: fileName, uploaded: uploaded, total: total, segmentIndex: segmentIndex, segmentCount: segmentCount, speed: 0, stateText: stateText)
        Task {
            for activity in Activity<UploadActivityAttributes>.activities {
                await activity.end(.init(state: state, staleDate: nil), dismissalPolicy: .immediate)
            }
        }
    }
}
