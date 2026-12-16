import ActivityKit
import SwiftUI
import WidgetKit

/// Widget extension Live Activity upload: Dynamic Island + Lock Screen.
/// Hanya menggambar state yang dikirim app utama lewat ActivityKit.
@main
struct UploadLiveActivityBundle: WidgetBundle {
    var body: some Widget {
        UploadLiveActivityWidget()
    }
}

struct UploadLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: UploadActivityAttributes.self) { context in
            lockScreenView(context: context)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Text(context.state.percentText)
                        .font(.title3.bold())
                        .monospacedDigit()
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title3)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(context.state.displayFileName)
                            .lineLimit(1)
                            .font(.footnote)
                        ProgressView(value: context.state.progress)
                        Text(context.state.detailText)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            } compactLeading: {
                Text(context.state.percentText)
                    .font(.caption.bold())
                    .monospacedDigit()
            } compactTrailing: {
                ProgressView(value: context.state.progress)
                    .progressViewStyle(.circular)
                    .frame(width: 20, height: 20)
            } minimal: {
                Image(systemName: "arrow.up.circle.fill")
            }
        }
    }

    private func lockScreenView(
        context: ActivityViewContext<UploadActivityAttributes>
    ) -> some View {
        let state = context.state
        return VStack(alignment: .leading, spacing: 8) {
            Text(state.stateText)
                .font(.caption2.bold())
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(state.speedBytesPerSec > 0 ? Color.blue : Color.gray))
                .foregroundStyle(.white)
            HStack(spacing: 8) {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.title3)
                Text(state.displayFileName)
                    .lineLimit(1)
                    .font(.headline)
                Spacer()
                Text(state.percentText)
                    .font(.title2.bold())
                    .monospacedDigit()
            }
            progressBar(progress: state.progress, height: 8)
            HStack {
                Text(state.speedText)
                Spacer()
                Text(state.etaText)
                Spacer()
                Text(state.sizeText)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .monospacedDigit()
        }
        .padding()
    }

    private func progressBar(progress: Double, height: CGFloat) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: height / 2)
                    .fill(Color.white.opacity(0.2))
                RoundedRectangle(cornerRadius: height / 2)
                    .fill(Color.blue)
                    .frame(width: max(0, proxy.size.width * CGFloat(min(max(progress, 0), 1))))
            }
        }
        .frame(height: height)
    }
}
