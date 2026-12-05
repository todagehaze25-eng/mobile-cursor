import ActivityKit
import Foundation

/// Dynamic Island / Live Activity controller.
/// Agent execution continues on the VPS even if the iOS app is suspended or killed.
@MainActor
final class AgentLiveActivityManager {
    static let shared = AgentLiveActivityManager()

    private var activities: [String: Activity<AgentActivityAttributes>] = [:]

    func start(run: AgentRunPayload) async {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        // End previous activity for same chat
        for (id, activity) in activities where activity.attributes.chatId == run.chatId {
            await end(activity, status: .cancelled)
            activities[id] = nil
        }

        let attributes = AgentActivityAttributes(runId: run.runId, chatId: run.chatId, chatTitle: run.title)
        let state = AgentActivityAttributes.ContentState(
            status: AgentRunStatus.running.rawValue,
            progressLabel: "Working…",
            startedAt: run.startedAt
        )
        do {
            let activity = try Activity.request(
                attributes: attributes,
                content: .init(state: state, staleDate: nil),
                pushType: nil
            )
            activities[run.runId] = activity
        } catch {
            print("Live Activity start failed: \(error)")
        }
    }

    func updateProgress(runId: String, label: String, status: AgentRunStatus) async {
        guard let activity = activities[runId] else { return }
        var state = activity.content.state
        state.progressLabel = label
        state.status = status.rawValue
        await activity.update(.init(state: state, staleDate: nil))
    }

    func finish(runId: String, status: AgentRunStatus) async {
        guard let activity = activities[runId] else { return }
        var state = activity.content.state
        state.status = status.rawValue
        state.progressLabel = status == .completed ? "Done" : "Failed"
        state.finishedAt = Date()
        await activity.update(.init(state: state, staleDate: nil))
        // Keep checkmark visible briefly on the Island, then dismiss
        try? await Task.sleep(nanoseconds: 8_000_000_000)
        await activity.end(.init(state: state, staleDate: nil), dismissalPolicy: .after(.now + 60))
        activities[runId] = nil
    }

    private func end(_ activity: Activity<AgentActivityAttributes>, status: AgentRunStatus) async {
        var state = activity.content.state
        state.status = status.rawValue
        state.finishedAt = Date()
        await activity.end(.init(state: state, staleDate: nil), dismissalPolicy: .immediate)
    }

    /// Rehydrate Island state after app relaunch using active VPS runs.
    func refreshFromServer() async {
        guard let runs = try? await AppState.shared.api.activeRuns() else { return }
        for run in runs {
            guard let runId = run["id"] as? String,
                  let chatId = run["chat_id"] as? String else { continue }
            if activities[runId] != nil { continue }
            let title = (run["chat_title"] as? String) ?? "Agent"
            let startedAt: Date
            if let s = run["started_at"] as? String, let d = ISO8601DateFormatter().date(from: s) {
                startedAt = d
            } else {
                startedAt = Date()
            }
            await start(run: AgentRunPayload(["run_id": runId, "chat_id": chatId, "chat_title": title, "started_at": ISO8601DateFormatter().string(from: startedAt)])!)
            if let label = run["progress_label"] as? String {
                await updateProgress(runId: runId, label: label, status: .running)
            }
        }
        // Mark locally tracked runs that are no longer active as completed
        let activeIds = Set(runs.compactMap { $0["id"] as? String })
        for (id, _) in activities where !activeIds.contains(id) {
            await finish(runId: id, status: .completed)
        }
    }
}
