import SwiftUI

struct VPSSettingsView: View {
    @EnvironmentObject private var appState: AppState
    @State private var host = ""
    @State private var port = "22"
    @State private var username = "root"
    @State private var password = ""
    @State private var privateKey = ""
    @State private var useKey = false
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        Form {
            Section("SSH") {
                TextField("IP-адрес VPS", text: $host)
                TextField("SSH Port", text: $port).keyboardType(.numberPad)
                TextField("Username", text: $username)
                Toggle("Использовать Private Key", isOn: $useKey)
                if useKey {
                    TextEditor(text: $privateKey)
                        .frame(minHeight: 100)
                        .font(.system(.footnote, design: .monospaced))
                } else {
                    SecureField("Пароль", text: $password)
                }
            }
            Section {
                Button {
                    Task { await reprovision() }
                } label: {
                    HStack {
                        if busy { ProgressView() }
                        Text("Подключить и настроить сервер")
                    }
                }
                .disabled(busy)
            }
            if !appState.bootstrapLog.isEmpty {
                Section("Лог bootstrap.sh") {
                    ForEach(Array(appState.bootstrapLog.suffix(40).enumerated()), id: \.offset) { _, line in
                        Text(line).font(.caption2.monospaced())
                    }
                }
            }
            if let message {
                Section { Text(message).foregroundStyle(.secondary) }
            }
            Section {
                Button("Отключить сервер", role: .destructive) {
                    appState.keychain.clearServerConfig()
                    appState.websocket.disconnect()
                    appState.isBootstrapped = false
                }
            }
        }
        .navigationTitle("VPS Сервер")
        .onAppear {
            if let ssh = appState.keychain.loadSSH() {
                host = ssh.host
                port = String(ssh.port)
                username = ssh.username
                password = ssh.password ?? ""
                privateKey = ssh.privateKey ?? ""
                useKey = !(ssh.privateKey ?? "").isEmpty
            } else if let cfg = appState.keychain.loadServerConfig() {
                host = cfg.host
            }
        }
    }

    private func reprovision() async {
        busy = true
        message = nil
        appState.bootstrapLog = []
        let creds = SSHCredentials(
            host: host, port: Int(port) ?? 22, username: username,
            password: useKey ? nil : password,
            privateKey: useKey ? privateKey : nil
        )
        do {
            let result = try await appState.ssh.provision(credentials: creds) { line in
                appState.bootstrapLog.append(line)
            }
            appState.keychain.saveServerConfig(ServerConfig(host: result.host, port: result.port, token: result.token, useTLS: true))
            await appState.bootstrapSession()
            message = "Сервер настроен"
            Haptics.success()
        } catch {
            message = error.localizedDescription
        }
        busy = false
    }
}
