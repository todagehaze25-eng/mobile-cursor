import Foundation
import Security

final class KeychainStore {
    private let serverKey = "mobilecursor.server"
    private let sshKey = "mobilecursor.ssh"

    func saveServerConfig(_ config: ServerConfig) {
        save(config, key: serverKey)
    }

    func loadServerConfig() -> ServerConfig? {
        load(ServerConfig.self, key: serverKey)
    }

    func clearServerConfig() {
        delete(key: serverKey)
    }

    func saveSSH(_ creds: SSHCredentialsDTO) {
        save(creds, key: sshKey)
    }

    func loadSSH() -> SSHCredentialsDTO? {
        load(SSHCredentialsDTO.self, key: sshKey)
    }

    private func save<T: Codable>(_ value: T, key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        delete(key: key)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    private func load<T: Codable>(_ type: T.Type, key: String) -> T? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private func delete(key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(query as CFDictionary)
    }
}

struct SSHCredentialsDTO: Codable {
    var host: String
    var port: Int
    var username: String
    var password: String?
    var privateKey: String?
}
