import Foundation
import Citadel
import NIO
import NIOSSH
import Crypto

/// Zero-touch VPS provisioner. Uploads via shell+base64 (no SFTP) for max compatibility.
final class SSHProvisioner {
    struct Result {
        let token: String
        let wssURL: String
        let httpsURL: String?
        let host: String
        let port: Int
    }

    func provision(
        credentials: SSHCredentials,
        onLog: @escaping @MainActor (String) -> Void
    ) async throws -> Result {
        await onLog("Connecting to \(credentials.host):\(credentials.port)…")

        let authMethod = try Self.makeAuth(credentials)
        let client = try await Self.connectWithFallback(
            host: credentials.host,
            port: credentials.port,
            auth: authMethod,
            onLog: onLog
        )
        defer { Task { try? await client.close() } }

        await onLog("SSH OK — preparing remote dirs…")
        _ = try await client.executeCommand(
            "mkdir -p /tmp/mobile-cursor-bundle /tmp/mc-parts && rm -f /tmp/mc-bundle.tar.gz /tmp/mobile-cursor-bootstrap.sh /tmp/mc-bundle.b64 /tmp/mc-bootstrap.b64",
            mergeStreams: true
        )

        let bootstrap = try Self.loadResourceText(name: "bootstrap", ext: "sh")
        let bundleData = try Self.loadResourceData(name: "agent-bundle", ext: "tar.gz")

        await onLog("Uploading bootstrap.sh via shell…")
        try await Self.uploadBase64(
            client: client,
            data: Data(bootstrap.utf8),
            remoteB64: "/tmp/mc-bootstrap.b64",
            remoteOut: "/tmp/mobile-cursor-bootstrap.sh",
            onLog: onLog
        )
        _ = try await client.executeCommand("chmod +x /tmp/mobile-cursor-bootstrap.sh", mergeStreams: true)

        await onLog("Uploading agent package (\(bundleData.count / 1024) KB)…")
        try await Self.uploadBase64(
            client: client,
            data: bundleData,
            remoteB64: "/tmp/mc-bundle.b64",
            remoteOut: "/tmp/mc-bundle.tar.gz",
            onLog: onLog
        )
        _ = try await client.executeCommand(
            "rm -rf /tmp/mobile-cursor-bundle/* && mkdir -p /tmp/mobile-cursor-bundle && tar -xzf /tmp/mc-bundle.tar.gz -C /tmp/mobile-cursor-bundle",
            mergeStreams: true
        )

        await onLog("Running zero-touch bootstrap (may take several minutes)…")
        let buffer = try await client.executeCommand(
            "BUNDLE_DIR=/tmp/mobile-cursor-bundle bash /tmp/mobile-cursor-bootstrap.sh",
            maxResponseSize: 8_000_000,
            mergeStreams: true
        )
        let text = String(buffer: buffer)

        var token: String?
        var wss: String?
        var https: String?
        for line in text.split(whereSeparator: { (ch: Character) in ch.isNewline }).map(String.init) {
            await onLog(line)
            if line.hasPrefix("TOKEN ") {
                token = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("URL ") {
                wss = String(line.dropFirst(4)).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("HTTPS ") {
                https = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("ERROR ") {
                throw ProvisionError.remote(String(line.dropFirst(6)))
            }
        }
        guard let token, let wss else { throw ProvisionError.incompleteOutput }
        return Result(token: token, wssURL: wss, httpsURL: https, host: credentials.host, port: 8443)
    }

    /// Chunked base64 upload over `printf` — works without SFTP subsystem.
    private static func uploadBase64(
        client: SSHClient,
        data: Data,
        remoteB64: String,
        remoteOut: String,
        onLog: @escaping @MainActor (String) -> Void
    ) async throws {
        let b64 = data.base64EncodedString()
        _ = try await client.executeCommand("rm -f \(remoteB64) \(remoteOut) /tmp/mc-parts/*; mkdir -p /tmp/mc-parts", mergeStreams: true)

        let chunk = 24_000
        var i = 0
        var part = 0
        while i < b64.count {
            let end = min(i + chunk, b64.count)
            let startIdx = b64.index(b64.startIndex, offsetBy: i)
            let endIdx = b64.index(b64.startIndex, offsetBy: end)
            let slice = String(b64[startIdx..<endIdx])
            // Escape single quotes for shell
            let escaped = slice.replacingOccurrences(of: "'", with: "'\\''")
            let remotePart = String(format: "/tmp/mc-parts/%05d", part)
            _ = try await client.executeCommand("printf '%s' '\(escaped)' > \(remotePart)", mergeStreams: true)
            i = end
            part += 1
            if part % 8 == 0 {
                await onLog("Uploaded chunk \(part)…")
            }
        }
        let decode = try await client.executeCommand(
            "cat /tmp/mc-parts/* > \(remoteB64) && base64 -d \(remoteB64) > \(remoteOut) && rm -rf /tmp/mc-parts \(remoteB64) && ls -la \(remoteOut)",
            mergeStreams: true
        )
        await onLog(String(buffer: decode).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func makeAuth(_ credentials: SSHCredentials) throws -> SSHAuthenticationMethod {
        if let keyPEM = credentials.privateKey?.trimmingCharacters(in: .whitespacesAndNewlines), !keyPEM.isEmpty {
            return try makeKeyAuth(username: credentials.username, pem: keyPEM)
        }
        if let password = credentials.password, !password.isEmpty {
            return .passwordBased(username: credentials.username, password: password)
        }
        throw ProvisionError.missingCredentials
    }

    private static func connectWithFallback(
        host: String,
        port: Int,
        auth: SSHAuthenticationMethod,
        onLog: @escaping @MainActor (String) -> Void
    ) async throws -> SSHClient {
        let attempts: [(String, SSHAlgorithms)] = [
            ("default", SSHAlgorithms()),
            ("legacy-all", .all),
        ]
        var lastError: Error?
        for (label, algorithms) in attempts {
            await onLog("SSH handshake (\(label))…")
            do {
                return try await SSHClient.connect(
                    host: host,
                    port: port,
                    authenticationMethod: auth,
                    hostKeyValidator: .acceptAnything(),
                    reconnect: .never,
                    algorithms: algorithms,
                    protocolOptions: [.maximumPacketSize(1 << 20)],
                    group: MultiThreadedEventLoopGroup.singleton,
                    connectTimeout: .seconds(45)
                )
            } catch {
                lastError = error
                await onLog("Handshake \(label) failed: \(error.localizedDescription)")
            }
        }
        throw lastError ?? ProvisionError.incompleteOutput
    }

    private static func makeKeyAuth(username: String, pem: String) throws -> SSHAuthenticationMethod {
        do {
            let key = try Curve25519.Signing.PrivateKey(sshEd25519: pem)
            return .ed25519(username: username, privateKey: key)
        } catch {}
        do {
            let rsa = try Insecure.RSA.PrivateKey(sshRsa: pem)
            return .rsa(username: username, privateKey: rsa)
        } catch {
            throw ProvisionError.keyParseFailed
        }
    }

    private static func loadResourceText(name: String, ext: String) throws -> String {
        guard let url = Bundle.main.url(forResource: name, withExtension: ext) else {
            throw ProvisionError.missingBundle
        }
        return try String(contentsOf: url, encoding: .utf8)
    }

    private static func loadResourceData(name: String, ext: String) throws -> Data {
        guard let url = Bundle.main.url(forResource: name, withExtension: ext) else {
            throw ProvisionError.missingBundle
        }
        return try Data(contentsOf: url)
    }
}

enum ProvisionError: LocalizedError {
    case missingCredentials, incompleteOutput, remote(String), missingBundle, keyParseFailed
    var errorDescription: String? {
        switch self {
        case .missingCredentials: return "Укажите пароль или SSH private key"
        case .incompleteOutput: return "Bootstrap завершился без TOKEN/URL"
        case .remote(let m): return m
        case .missingBundle: return "В приложении нет agent-bundle / bootstrap.sh"
        case .keyParseFailed: return "Не удалось разобрать SSH-ключ (нужен OpenSSH Ed25519/RSA PEM)"
        }
    }
}
