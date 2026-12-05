import ActivityKit
import WidgetKit
import SwiftUI

@main
struct AgentActivityWidgetBundle: WidgetBundle {
    var body: some Widget {
        AgentLiveActivityWidget()
    }
}

struct AgentLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AgentActivityAttributes.self) { context in
            // Lock screen / banner
            HStack(spacing: 12) {
                statusIcon(context.state)
                VStack(alignment: .leading, spacing: 2) {
                    Text(context.attributes.chatTitle)
                        .font(.headline)
                        .lineLimit(1)
                    Text(context.state.isRunning
                         ? "\(context.state.elapsedMinutes) min · \(context.state.progressLabel)"
                         : context.state.progressLabel)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if context.state.isRunning {
                    ProgressView()
                }
            }
            .padding()
            .activityBackgroundTint(.black.opacity(0.35))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    statusIcon(context.state)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.attributes.chatTitle)
                            .font(.headline)
                            .lineLimit(1)
                        Text(context.state.progressLabel)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if context.state.isRunning {
                        Text("\(context.state.elapsedMinutes)m")
                            .font(.title3.monospacedDigit().weight(.bold))
                            .foregroundStyle(.cyan)
                    } else {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .font(.title3)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(context.state.isRunning
                         ? "Agent работает на VPS · \(context.state.elapsedMinutes) мин"
                         : (context.state.status == "completed" ? "Готово" : "Ошибка"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } compactLeading: {
                statusIcon(context.state)
            } compactTrailing: {
                if context.state.isRunning {
                    Text("\(max(context.state.elapsedMinutes, 1))m")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.cyan)
                } else {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
            } minimal: {
                if context.state.isRunning {
                    Text("\(max(context.state.elapsedMinutes, 1))")
                        .font(.caption2.monospacedDigit())
                } else {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
            }
        }
    }

    @ViewBuilder
    private func statusIcon(_ state: AgentActivityAttributes.ContentState) -> some View {
        if state.isRunning {
            Image(systemName: "sparkles")
                .foregroundStyle(.cyan)
        } else if state.status == "completed" {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
        } else {
            Image(systemName: "xmark.circle.fill")
                .foregroundStyle(.orange)
        }
    }
}
