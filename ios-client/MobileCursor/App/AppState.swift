import Foundation
import SwiftUI
import Combine

@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    @Published var isBootstrapped: Bool
    @Published var chats: [Chat] = []
    @Published var selectedChatID: String?
    @Published var providers: [APIProfile] = []
    @Published var modelRoles: ModelRoles = .empty
    @Published var mcpServers: [MCPServer] = []
    @Published var pendingApprovals: [Approval] = []
    @Published var resources: VPSResources?
    @Published var streamingText: [String: String] = [:]
    @Published var streamingThinking: [String: String] = [:]
    @Published var colorSchemeOverride: ColorScheme? = nil
    @Published var connectionStatus: ConnectionStatus = .disconnected
    @Published var bootstrapLog: [String] = []

    let keychain = KeychainStore()
    let api: APIClient
    let websocket: WebSocketClient
    let ssh = SSHProvisioner()

    private var cancellables = Set<AnyCancellable>()

    private init() {
        let hasServer = KeychainStore().loadServerConfig() != nil
        self.isBootstrapped = hasServer
        self.api = APIClient(keychain: KeychainStore())
        self.websocket = WebSocketClient(keychain: KeychainStore())
        bindWebSocket()
        if hasServer {
            Task { await bootstrapSession() }
        }
    }

    func bootstrapSession() async {
        connectionStatus = .connecting
        do {
            _ = try await api.health()
            await refreshAll()
            websocket.connect()
            connectionStatus = .connected
            await AgentLiveActivityManager.shared.refreshFromServer()
        } catch {
            connectionStatus = .error(error.localizedDescription)
        }
    }

    func refreshAll() async {
        async let c: () = refreshChats()
        async let p: () = refreshProviders()
        async let m: () = refreshMCP()
        async let a: () = refreshApprovals()
        async let r: () = refreshResources()
        _ = await (c, p, m, a, r)
    }

    func refreshChats() async {
        if let list = try? await api.listChats() { chats = list }
    }

    func refreshProviders() async {
        if let list = try? await api.listProviders() { providers = list }
        if let roles = try? await api.getModelRoles() { modelRoles = roles }
    }

    func refreshMCP() async {
        if let list = try? await api.listMCPServers() { mcpServers = list }
    }

    func refreshApprovals() async {
        if let list = try? await api.pendingApprovals() { pendingApprovals = list }
    }

    func refreshResources() async {
        if let res = try? await api.resources() { resources = res }
    }

    private func bindWebSocket() {
        websocket.eventPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] event in
                self?.handle(event: event)
            }
            .store(in: &cancellables)
    }

    private func handle(event: WSEvent) {
        switch event.type {
        case "hello":
            connectionStatus = .connected
        case "assistant_delta":
            if let chatId = event.payload.string("chat_id"), let text = event.payload.string("text") {
                streamingText[chatId, default: ""] += text
            }
        case "thinking_delta":
            if let chatId = event.payload.string("chat_id"), let text = event.payload.string("text") {
                streamingThinking[chatId, default: ""] += text
            }
        case "message", "chat_updated":
            Task { await refreshChats() }
            if let chatId = event.payload.string("chat_id") ?? event.payload.string("id") {
                streamingText[chatId] = nil
                streamingThinking[chatId] = nil
                NotificationCenter.default.post(name: .chatMessagesUpdated, object: chatId)
            }
        case "approval_required":
            Task { await refreshApprovals() }
            Haptics.warning()
        case "approval_resolved":
            Task { await refreshApprovals() }
        case "run_started":
            if let run = AgentRunPayload(event.payload) {
                Task { await AgentLiveActivityManager.shared.start(run: run) }
            }
            Task { await refreshChats() }
        case "run_progress":
            if let runId = event.payload.string("run_id"),
               let label = event.payload.string("label") {
                Task { await AgentLiveActivityManager.shared.updateProgress(runId: runId, label: label, status: .running) }
            }
        case "run_finished":
            if let runId = event.payload.string("run_id") {
                let status = event.payload.string("status") == "completed" ? AgentRunStatus.completed : .failed
                Task { await AgentLiveActivityManager.shared.finish(runId: runId, status: status) }
            }
            if let chatId = event.payload.string("chat_id") {
                streamingText[chatId] = nil
                streamingThinking[chatId] = nil
            }
            Task { await refreshChats() }
            Haptics.success()
        default:
            break
        }
    }
}

enum ConnectionStatus: Equatable {
    case disconnected, connecting, connected, error(String)
}

extension Notification.Name {
    static let chatMessagesUpdated = Notification.Name("chatMessagesUpdated")
}
