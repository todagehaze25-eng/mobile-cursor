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

        let authMethod: SSHAuthenticationMethod
        if let keyPEM = credentials.privateKey?.trimmingCharacters(in: .whitespacesAndNewlines), !keyPEM.isEmpty {
            authMethod = try Self.makeKeyAuth(username: credentials.username, pem: keyPEM)
        } else if let password = credentials.password {
            authMethod = .passwordBased(username: credentials.username, password: password)
        } else {
            throw ProvisionError.missingCredentials
        }

        // Enable legacy algos for cheap VPS images that still advertise them.
        var algorithms = SSHAlgorithms()
        algorithms.transportProtectionSchemes = .add([AES128CTR.self])
        algorithms.keyExchangeAlgorithms = .add([
            DiffieHellmanGroup14Sha1.self,
            DiffieHellmanGroup14Sha256.self
        ])

        let settings = SSHClientSettings(
            host: credentials.host,
            port: credentials.port,
            authenticationMethod: { authMethod },
            hostKeyValidator: .acceptAnything(),
            algorithms: algorithms
        )
        let client = try await SSHClient.connect(to: settings)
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
        for line in text.split(whereSeparator: \.isNewline).map(String.init) {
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

    private static func makeKeyAuth(username: String, pem: String) throws -> SSHAuthenticationMethod {
        // Prefer Ed25519 OpenSSH keys (best supported path in Citadel / NIOSSH)
        do {
            let key = try Curve25519.Signing.PrivateKey(sshEd25519: pem)
            return .ed25519(username: username, privateKey: key)
        } catch {
            // fall through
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
            var offset = 0
            let chunk = 32_768
            while offset < data.count {
                let end = min(offset + chunk, data.count)
                let slice = [UInt8](data[offset..<end])
                var buffer = ByteBufferAllocator().buffer(capacity: slice.count)
                buffer.writeBytes(slice)
                try await file.write(buffer, at: offset)
                offset = end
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
        case .missingCredentials: return "Provide password or private key"
        case .incompleteOutput: return "Bootstrap finished without TOKEN/URL"
        case .remote(let m): return m
        case .missingBundle: return "Agent bundle / bootstrap.sh missing from app resources"
        case .keyParseFailed: return "Could not parse SSH key (use Ed25519/RSA OpenSSH PEM or password)"
        }
    }
}
