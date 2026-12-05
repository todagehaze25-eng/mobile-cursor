import Foundation
import Citadel
import NIO
import NIOSSH
import Crypto

/// Streams bootstrap.sh over SSH and parses PROGRESS / TOKEN / URL lines.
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

        await onLog("Preparing remote directories…")
        _ = try await client.executeCommand("mkdir -p /tmp/mobile-cursor-bundle", mergeStreams: true)

        let bootstrap = try Self.loadResourceText(name: "bootstrap", ext: "sh")
        let bundleData = try Self.loadResourceData(name: "agent-bundle", ext: "tar.gz")

        await onLog("Uploading via SFTP…")
        let sftp = try await client.openSFTP()
        try await Self.sftpWrite(sftp: sftp, path: "/tmp/mobile-cursor-bootstrap.sh", data: Data(bootstrap.utf8))
        try await Self.sftpWrite(sftp: sftp, path: "/tmp/mc-bundle.tar.gz", data: bundleData)
        try await sftp.close()

        _ = try await client.executeCommand(
            "chmod +x /tmp/mobile-cursor-bootstrap.sh && rm -rf /tmp/mobile-cursor-bundle/* && mkdir -p /tmp/mobile-cursor-bundle && tar -xzf /tmp/mc-bundle.tar.gz -C /tmp/mobile-cursor-bundle",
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

    private static func makeAuth(_ credentials: SSHCredentials) throws -> SSHAuthenticationMethod {
        if let keyPEM = credentials.privateKey?.trimmingCharacters(in: .whitespacesAndNewlines), !keyPEM.isEmpty {
            return try makeKeyAuth(username: credentials.username, pem: keyPEM)
        }
        if let password = credentials.password, !password.isEmpty {
            return .passwordBased(username: credentials.username, password: password)
        }
        throw ProvisionError.missingCredentials
    }

    /// Try modern defaults first, then legacy `SSHAlgorithms.all` (common on cheap VPS).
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
        } catch {
            // fall through to RSA
        }
        do {
            let rsa = try Insecure.RSA.PrivateKey(sshRsa: pem)
            return .rsa(username: username, privateKey: rsa)
        } catch {
            throw ProvisionError.keyParseFailed
        }
    }

    private static func sftpWrite(sftp: SFTPClient, path: String, data: Data) async throws {
        try await sftp.withFile(filePath: path, flags: [.write, .forceCreate]) { file in
            var offset: UInt64 = 0
            let chunk = 32_768
            while offset < UInt64(data.count) {
                let start = Int(offset)
                let end = min(start + chunk, data.count)
                let slice = [UInt8](data[start..<end])
                var buffer = ByteBufferAllocator().buffer(capacity: slice.count)
                buffer.writeBytes(slice)
                try await file.write(buffer, at: offset)
                offset = UInt64(end)
            }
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
