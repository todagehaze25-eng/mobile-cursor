import Foundation

actor APIClient {
    private let keychain: KeychainStore
    private let session: URLSession

    init(keychain: KeychainStore) {
        self.keychain = keychain
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 120
        cfg.waitsForConnectivity = true
        self.session = URLSession(configuration: cfg)
    }

    private func config() throws -> ServerConfig {
        guard let c = keychain.loadServerConfig() else {
            throw APIError.notConfigured
        }
        return c
    }

    private func request(
        _ path: String,
        method: String = "GET",
        body: Encodable? = nil,
        query: [URLQueryItem] = []
    ) async throws -> Data {
        let cfg = try config()
        var url = cfg.httpsBase.appendingPathComponent(path.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
        if !query.isEmpty {
            var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)!
            comps.queryItems = query
            url = comps.url!
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("Bearer \(cfg.token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let body {
            req.httpBody = try JSONEncoder().encode(AnyEncodable(body))
        }
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw APIError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            let msg = String(data: data, encoding: .utf8) ?? "HTTP \(http.statusCode)"
            throw APIError.http(http.statusCode, msg)
        }
        return data
    }

    private func decode<T: Decodable>(_ type: T.Type, data: Data) throws -> T {
        try JSONDecoder().decode(T.self, from: data)
    }

    func health() async throws -> [String: Bool] {
        let data = try await request("/api/health")
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Bool]) ?? ["ok": true]
    }

    func resources() async throws -> VPSResources {
        try decode(VPSResources.self, data: try await request("/api/resources"))
    }

    func listChats() async throws -> [Chat] {
        try decode([Chat].self, data: try await request("/api/chats"))
    }

    func createChat(title: String = "New Chat") async throws -> Chat {
        struct Body: Encodable { let title: String }
        return try decode(Chat.self, data: try await request("/api/chats", method: "POST", body: Body(title: title)))
    }

    func messages(chatId: String) async throws -> [ChatMessage] {
        try decode([ChatMessage].self, data: try await request("/api/chats/\(chatId)/messages"))
    }

    func sendMessage(chatId: String, content: String, profileId: String?, model: String?) async throws -> [String: String] {
        struct Body: Encodable {
            let content: String
            let profile_id: String?
            let model: String?
        }
        let data = try await request("/api/chats/\(chatId)/messages", method: "POST", body: Body(content: content, profile_id: profileId, model: model))
        return (try JSONSerialization.jsonObject(with: data) as? [String: String]) ?? [:]
    }

    func updateChat(chatId: String, profileId: String?, model: String?) async throws -> Chat {
        struct Body: Encodable { let profile_id: String?; let model: String? }
        return try decode(Chat.self, data: try await request("/api/chats/\(chatId)", method: "PATCH", body: Body(profile_id: profileId, model: model)))
    }

    func listProviders() async throws -> [APIProfile] {
        try decode([APIProfile].self, data: try await request("/api/providers"))
    }

    func createProvider(name: String, protocolType: ProtocolType, baseURL: String, apiKey: String?, headers: [String: String]) async throws -> APIProfile {
        struct Body: Encodable {
            let name: String
            let `protocol`: String
            let base_url: String
            let api_key: String?
            let custom_headers: [String: String]
        }
        return try decode(
            APIProfile.self,
            data: try await request(
                "/api/providers",
                method: "POST",
                body: Body(name: name, protocol: protocolType.rawValue, base_url: baseURL, api_key: apiKey, custom_headers: headers)
            )
        )
    }

    func refreshModels(profileId: String) async throws -> [String] {
        struct Resp: Decodable { let models: [String] }
        return try decode(Resp.self, data: try await request("/api/providers/\(profileId)/refresh-models", method: "POST")).models
    }

    func getModelRoles() async throws -> ModelRoles {
        try decode(ModelRoles.self, data: try await request("/api/providers/roles/current"))
    }

    func setModelRoles(_ roles: ModelRoles) async throws -> ModelRoles {
        try decode(ModelRoles.self, data: try await request("/api/providers/roles/current", method: "PUT", body: roles))
    }

    func listMCPServers() async throws -> [MCPServer] {
        try decode([MCPServer].self, data: try await request("/api/mcp/servers"))
    }

    func mcpPresets() async throws -> [MCPPreset] {
        try decode([MCPPreset].self, data: try await request("/api/mcp/presets"))
    }

    func installMCPPreset(key: String, env: [String: String]) async throws -> MCPServer {
        struct Body: Encodable { let preset_key: String; let env: [String: String] }
        return try decode(MCPServer.self, data: try await request("/api/mcp/servers/from-preset", method: "POST", body: Body(preset_key: key, env: env)))
    }

    func addMCPFromJSON(_ json: [String: Any]) async throws -> MCPServer {
        let data = try JSONSerialization.data(withJSONObject: json)
        let cfg = try config()
        var req = URLRequest(url: cfg.httpsBase.appendingPathComponent("api/mcp/servers"))
        req.httpMethod = "POST"
        req.setValue("Bearer \(cfg.token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // Normalize Cursor-style mcpServers blob if needed
        if let mcpServers = json["mcpServers"] as? [String: Any], let first = mcpServers.first {
            var body: [String: Any] = [
                "name": first.key,
                "transport": "stdio",
                "command": (first.value as? [String: Any])?["command"] as? String ?? "",
                "args": (first.value as? [String: Any])?["args"] as? [String] ?? [],
                "env": (first.value as? [String: Any])?["env"] as? [String: String] ?? [:]
            ]
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        } else {
            req.httpBody = data
        }
        let (respData, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw APIError.http((resp as? HTTPURLResponse)?.statusCode ?? 0, String(data: respData, encoding: .utf8) ?? "")
        }
        return try decode(MCPServer.self, data: respData)
    }

    func pendingApprovals() async throws -> [Approval] {
        try decode([Approval].self, data: try await request("/api/approvals/pending"))
    }

    func decideApproval(id: String, decision: String) async throws {
        struct Body: Encodable { let decision: String }
        _ = try await request("/api/approvals/\(id)/decide", method: "POST", body: Body(decision: decision))
    }

    func fileTree(chatId: String) async throws -> [FileEntry] {
        struct Resp: Decodable { let entries: [FileEntry] }
        return try decode(Resp.self, data: try await request("/api/workspace/\(chatId)/tree")).entries
    }

    func readFile(chatId: String, path: String) async throws -> String {
        struct Resp: Decodable { let content: String }
        return try decode(Resp.self, data: try await request("/api/workspace/\(chatId)/file", query: [URLQueryItem(name: "path", value: path)])).content
    }

    func shell(chatId: String, command: String) async throws -> (Int, String, String) {
        struct Body: Encodable { let command: String; let timeout: Int }
        struct Resp: Decodable { let exit_code: Int; let stdout: String; let stderr: String }
        let r = try decode(Resp.self, data: try await request("/api/workspace/\(chatId)/shell", method: "POST", body: Body(command: command, timeout: 120)))
        return (r.exit_code, r.stdout, r.stderr)
    }

    func gitDiff(chatId: String) async throws -> String {
        struct Resp: Decodable { let diff: String }
        return try decode(Resp.self, data: try await request("/api/workspace/\(chatId)/diff")).diff
    }

    func activeRuns() async throws -> [[String: Any]] {
        let data = try await request("/api/runs/active")
        return (try JSONSerialization.jsonObject(with: data) as? [[String: Any]]) ?? []
    }
}

enum APIError: LocalizedError {
    case notConfigured, invalidResponse, http(Int, String)
    var errorDescription: String? {
        switch self {
        case .notConfigured: return "VPS is not configured"
        case .invalidResponse: return "Invalid response"
        case .http(let c, let m): return "HTTP \(c): \(m)"
        }
    }
}

private struct AnyEncodable: Encodable {
    private let encodeFunc: (Encoder) throws -> Void
    init(_ value: Encodable) {
        self.encodeFunc = value.encode
    }
    func encode(to encoder: Encoder) throws { try encodeFunc(encoder) }
}
