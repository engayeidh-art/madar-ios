import ActivityKit
import SwiftUI
import WidgetKit

struct MadarFocusLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: MadarFocusAttributes.self) { context in
            // Lock Screen / Banner Live Activity
            let accent = Color(madarHex: context.state.accentHex)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: context.state.isRunning ? "timer" : "pause.circle.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(accent)

                    Text(context.state.taskTitle)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .foregroundStyle(.primary)

                    Spacer()

                    liveTimerText(state: context.state)
                        .font(.system(.title3, design: .rounded).monospacedDigit().bold())
                        .foregroundStyle(accent)
                }

                if context.state.mode == "countdown" {
                    ProgressView(value: context.state.progress)
                        .tint(accent)
                }

                HStack {
                    Text(context.state.isRunning ? "تركيز · مدار" : "متوقف · مدار")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("افتح")
                        .font(.caption2)
                        .foregroundStyle(accent)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .widgetURL(URL(string: "madar://focus"))
            .activityBackgroundTint(Color(.systemBackground).opacity(0.92))
            .activitySystemActionForegroundColor(accent)
        } dynamicIsland: { context in
            let accent = Color(madarHex: context.state.accentHex)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        Image(systemName: context.state.isRunning ? "timer" : "pause.fill")
                            .foregroundStyle(accent)
                        Text("مدار")
                            .font(.caption.bold())
                            .foregroundStyle(.secondary)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    liveTimerText(state: context.state)
                        .font(.system(.headline, design: .rounded).monospacedDigit().bold())
                        .foregroundStyle(accent)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(context.state.taskTitle)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        if context.state.mode == "countdown" {
                            ProgressView(value: context.state.progress)
                                .tint(accent)
                        }
                    }
                    .padding(.top, 2)
                }
            } compactLeading: {
                Image(systemName: context.state.isRunning ? "timer" : "pause.fill")
                    .font(.caption.bold())
                    .foregroundStyle(accent)
            } compactTrailing: {
                liveTimerText(state: context.state)
                    .font(.system(.caption, design: .rounded).monospacedDigit().bold())
                    .foregroundStyle(accent)
                    .frame(maxWidth: 58)
            } minimal: {
                Image(systemName: "timer")
                    .foregroundStyle(accent)
            }
            .widgetURL(URL(string: "madar://focus"))
            .keylineTint(accent)
        }
    }

    @ViewBuilder
    private func liveTimerText(state: MadarFocusAttributes.ContentState) -> some View {
        Group {
            if !state.isRunning {
                Text(formatSeconds(state.remainingSec))
            } else if state.mode == "countdown" {
                Text(timerInterval: state.startDate...state.endDate, countsDown: true)
            } else {
                Text(state.startDate, style: .timer)
            }
        }
        .environment(\.locale, MadarClock.locale)
    }

    private func formatSeconds(_ total: Int) -> String {
        let safe = max(0, total)
        let m = safe / 60
        let s = safe % 60
        return String(format: "%02d:%02d", m, s)
    }
}
