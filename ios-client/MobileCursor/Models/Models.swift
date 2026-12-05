import Foundation

struct ServerConfig: Codable, Equatable {
    var host: String
    var port: Int
    var token: String
    var useTLS: Bool

    var httpsBase: URL {
        var c = URLComponents()
        c.scheme = useTLS ? "https" : "http"
        c.host = host
        c.port = port
        return c.url!
    }

    var wsURL: URL {
        var c = URLComponents()
        c.scheme = useTLS ? "wss" : "ws"
        c.host = host
        c.port = port
        c.path = "/ws"
        c.queryItems = [URLQueryItem(name: "token", value: token)]
        return c.url!
    }
}

struct SSHCredentials: Equatable {
    var host: String
    var port: Int
    var username: String
    var password: String?
    var privateKey: String?
}

enum ProtocolType: String, Codable, CaseIterable, Identifiable {
    case openai_compat, anthropic, gemini, ollama, llamacpp
    var id: String { rawValue }
    var title: String {
        switch self {
        case .openai_compat: return "OpenAI Compatible"
        case .anthropic: return "Anthropic"
        case .gemini: return "Gemini"
        case .ollama: return "Ollama"
        case .llamacpp: return "Llama.cpp"
        }
    }
}

struct APIProfile: Codable, Identifiable, Hashable {
    let id: String
    var name: String
    var protocolType: ProtocolType
    var baseURL: String
    var hasAPIKey: Bool
    var customHeaders: [String: String]
    var models: [String]
    var isDefault: Bool
    var createdAt: String
    var updatedAt: String

    enum CodingKeys: String, CodingKey {
        case id, name, base_url, has_api_key, custom_headers, models, is_default, created_at, updated_at
        case protocolType = "protocol"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        protocolType = try c.decode(ProtocolType.self, forKey: .protocolType)
        baseURL = try c.decode(String.self, forKey: .base_url)
        hasAPIKey = try c.decode(Bool.self, forKey: .has_api_key)
        customHeaders = try c.decodeIfPresent([String: String].self, forKey: .custom_headers) ?? [:]
        models = try c.decodeIfPresent([String].self, forKey: .models) ?? []
        isDefault = try c.decodeIfPresent(Bool.self, forKey: .is_default) ?? false
        createdAt = try c.decodeIfPresent(String.self, forKey: .created_at) ?? ""
        updatedAt = try c.decodeIfPresent(String.self, forKey: .updated_at) ?? ""
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(protocolType, forKey: .protocolType)
        try c.encode(baseURL, forKey: .base_url)
        try c.encode(hasAPIKey, forKey: .has_api_key)
        try c.encode(customHeaders, forKey: .custom_headers)
        try c.encode(models, forKey: .models)
        try c.encode(isDefault, forKey: .is_default)
        try c.encode(createdAt, forKey: .created_at)
        try c.encode(updatedAt, forKey: .updated_at)
    }
}

struct ModelRoles: Codable {
    var primaryProfileId: String?
    var primaryModel: String?
    var backgroundProfileId: String?
    var backgroundModel: String?

    static let empty = ModelRoles(primaryProfileId: nil, primaryModel: nil, backgroundProfileId: nil, backgroundModel: nil)

    enum CodingKeys: String, CodingKey {
        case primary_profile_id, primary_model, background_profile_id, background_model
    }

    init(primaryProfileId: String?, primaryModel: String?, backgroundProfileId: String?, backgroundModel: String?) {
        self.primaryProfileId = primaryProfileId
        self.primaryModel = primaryModel
        self.backgroundProfileId = backgroundProfileId
        self.backgroundModel = backgroundModel
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        primaryProfileId = try c.decodeIfPresent(String.self, forKey: .primary_profile_id)
        primaryModel = try c.decodeIfPresent(String.self, forKey: .primary_model)
        backgroundProfileId = try c.decodeIfPresent(String.self, forKey: .background_profile_id)
        backgroundModel = try c.decodeIfPresent(String.self, forKey: .background_model)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(primaryProfileId, forKey: .primary_profile_id)
        try c.encodeIfPresent(primaryModel, forKey: .primary_model)
        try c.encodeIfPresent(backgroundProfileId, forKey: .background_profile_id)
        try c.encodeIfPresent(backgroundModel, forKey: .background_model)
    }
}

struct Chat: Codable, Identifiable, Hashable {
    let id: String
    var title: String
    var status: String
    var workspacePath: String
    var profileId: String?
    var model: String?
    var gitRemote: String?
    var gitBranch: String?
    var lastError: String?
    var createdAt: String
    var updatedAt: String
    var lastActivity: String

    enum CodingKeys: String, CodingKey {
        case id, title, status, model
        case workspacePath = "workspace_path"
        case profileId = "profile_id"
        case gitRemote = "git_remote"
        case gitBranch = "git_branch"
        case lastError = "last_error"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case lastActivity = "last_activity"
    }

    var statusLabel: String {
        switch status {
        case "running": return "Running"
        case "sleeping": return "Sleeping"
        case "tests_ok": return "Tests OK"
        case "error": return "Error"
        default: return "Active"
        }
    }
}

struct ChatMessage: Codable, Identifiable, Hashable {
    let id: String
    var chatId: String
    var role: String
    var content: String
    var thinking: String?
    var toolCalls: [[String: AnyCodable]]?
    var toolCallId: String?
    var createdAt: String
    var sequence: Int

    enum CodingKeys: String, CodingKey {
        case id, role, content, thinking, sequence
        case chatId = "chat_id"
        case toolCalls = "tool_calls"
        case toolCallId = "tool_call_id"
        case createdAt = "created_at"
    }
}

struct AnyCodable: Codable, Hashable {
    let value: Any

    init(_ value: Any) { self.value = value }

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { value = NSNull() }
        else if let v = try? c.decode(Bool.self) { value = v }
        else if let v = try? c.decode(Int.self) { value = v }
        else if let v = try? c.decode(Double.self) { value = v }
        else if let v = try? c.decode(String.self) { value = v }
        else if let v = try? c.decode([String: AnyCodable].self) { value = v }
        else if let v = try? c.decode([AnyCodable].self) { value = v }
        else { value = NSNull() }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch value {
        case let v as Bool: try c.encode(v)
        case let v as Int: try c.encode(v)
        case let v as Double: try c.encode(v)
        case let v as String: try c.encode(v)
        case let v as [String: AnyCodable]: try c.encode(v)
        case let v as [AnyCodable]: try c.encode(v)
        default: try c.encodeNil()
        }
    }

    static func == (lhs: AnyCodable, rhs: AnyCodable) -> Bool {
        String(describing: lhs.value) == String(describing: rhs.value)
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(String(describing: value))
    }
}

struct MCPServer: Codable, Identifiable, Hashable {
    let id: String
    var name: String
    var transport: String
    var command: String?
    var args: [String]
    var env: [String: String]
    var url: String?
    var enabledGlobal: Bool
    var presetKey: String?

    enum CodingKeys: String, CodingKey {
        case id, name, transport, command, args, env, url
        case enabledGlobal = "enabled_global"
        case presetKey = "preset_key"
        case headers
        case created_at, updated_at
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        transport = try c.decode(String.self, forKey: .transport)
        command = try c.decodeIfPresent(String.self, forKey: .command)
        args = try c.decodeIfPresent([String].self, forKey: .args) ?? []
        env = try c.decodeIfPresent([String: String].self, forKey: .env) ?? [:]
        url = try c.decodeIfPresent(String.self, forKey: .url)
        enabledGlobal = try c.decodeIfPresent(Bool.self, forKey: .enabledGlobal) ?? true
        presetKey = try c.decodeIfPresent(String.self, forKey: .presetKey)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(transport, forKey: .transport)
        try c.encodeIfPresent(command, forKey: .command)
        try c.encode(args, forKey: .args)
        try c.encode(env, forKey: .env)
        try c.encodeIfPresent(url, forKey: .url)
        try c.encode(enabledGlobal, forKey: .enabledGlobal)
        try c.encodeIfPresent(presetKey, forKey: .presetKey)
    }
}

struct MCPPreset: Codable, Identifiable {
    var id: String { key }
    let key: String
    let name: String
    let transport: String
    let command: String
    let args: [String]
    let envFields: [String]
    let description: String

    enum CodingKeys: String, CodingKey {
        case key, name, transport, command, args, description
        case envFields = "env_fields"
    }
}

struct Approval: Codable, Identifiable {
    let id: String
    var chatId: String
    var command: String
    var reason: String
    var riskLevel: String
    var status: String
    var createdAt: String

    enum CodingKeys: String, CodingKey {
        case id, command, reason, status
        case chatId = "chat_id"
        case riskLevel = "risk_level"
        case createdAt = "created_at"
    }
}

struct VPSResources: Codable {
    struct Mem: Codable { let total: Int64; let used: Int64; let percent: Double }
    struct Disk: Codable { let total: Int64; let used: Int64; let free: Int64; let percent: Double }
    let cpuPercent: Double
    let ram: Mem
    let swap: Mem
    let disk: Disk
    let hostname: String

    enum CodingKeys: String, CodingKey {
        case ram, swap, disk, hostname
        case cpuPercent = "cpu_percent"
    }
}

struct FileEntry: Codable, Identifiable, Hashable {
    var id: String { path }
    let path: String
    let name: String
    let isDir: Bool
    let size: Int

    enum CodingKeys: String, CodingKey {
        case path, name, size
        case isDir = "is_dir"
    }
}

struct WSEvent {
    let type: String
    let payload: [String: Any]

    init?(json: [String: Any]) {
        guard let type = json["type"] as? String else { return nil }
        self.type = type
        self.payload = json["payload"] as? [String: Any] ?? [:]
    }
}

extension Dictionary where Key == String, Value == Any {
    func string(_ key: String) -> String? { self[key] as? String }
}

struct AgentRunPayload {
    let runId: String
    let chatId: String
    let startedAt: Date
    let title: String

    init?(_ payload: [String: Any]) {
        guard let runId = payload["run_id"] as? String,
              let chatId = payload["chat_id"] as? String else { return nil }
        self.runId = runId
        self.chatId = chatId
        self.title = (payload["chat_title"] as? String) ?? "Agent"
        if let s = payload["started_at"] as? String,
           let d = ISO8601DateFormatter().date(from: s) {
            startedAt = d
        } else {
            startedAt = Date()
        }
    }
}

enum AgentRunStatus: String {
    case running, completed, failed, cancelled
}
