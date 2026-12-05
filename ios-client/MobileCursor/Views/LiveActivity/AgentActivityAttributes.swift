import ActivityKit
import Foundation

public struct AgentActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        public var status: String          // running | completed | failed
        public var progressLabel: String
        public var startedAt: Date
        public var finishedAt: Date?

        public init(status: String, progressLabel: String, startedAt: Date, finishedAt: Date? = nil) {
            self.status = status
            self.progressLabel = progressLabel
            self.startedAt = startedAt
            self.finishedAt = finishedAt
        }

        public var isRunning: Bool { status == "running" }

        public var elapsedMinutes: Int {
            let end = finishedAt ?? Date()
            return max(0, Int(end.timeIntervalSince(startedAt) / 60))
        }
    }

    public var runId: String
    public var chatId: String
    public var chatTitle: String

    public init(runId: String, chatId: String, chatTitle: String) {
        self.runId = runId
        self.chatId = chatId
        self.chatTitle = chatTitle
    }
}
