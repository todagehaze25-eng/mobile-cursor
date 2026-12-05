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
    @FocusState private var focused: Bool

    var body: some View {
        Form {
            Section("SSH") {
                TextField("IP-адрес VPS", text: $host)
                    .focused($focused)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("SSH Port", text: $port)
                    .focused($focused)
                    .keyboardType(.numberPad)
                TextField("Username", text: $username)
                    .focused($focused)
                Toggle("Использовать Private Key", isOn: $useKey)
                if useKey {
                    TextEditor(text: $privateKey)
                        .focused($focused)
                        .frame(minHeight: 100)
                        .font(.system(.footnote, design: .monospaced))
                } else {
                    SecureField("Пароль", text: $password)
                        .focused($focused)
                }
            }
            Section {
                Button {
                    focused = false
                    Keyboard.hide()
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
                Section {
                    Text(message)
                        .foregroundStyle(message.contains("настроен") ? Color.secondary : Color.orange)
                }
            }
            Section {
                Button("Отключить сервер", role: .destructive) {
                    appState.keychain.clearServerConfig()
                    appState.websocket.disconnect()
                    appState.isBootstrapped = false
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("VPS Сервер")
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Готово") {
                    focused = false
                    Keyboard.hide()
                }
            }
        }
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
        if useKey {
            guard !privateKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                message = "Вставьте SSH private key или выключите тумблер и введите пароль"
                busy = false
                return
            }
        } else if password.isEmpty {
            message = "Введите пароль root (или включите SSH Private Key)"
            busy = false
            return
        }
        let creds = SSHCredentials(
            host: host.trimmingCharacters(in: .whitespacesAndNewlines),
            port: Int(port) ?? 22,
            username: username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "root" : username,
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
            message = SSHErrorMapper.russian(error)
            Haptics.warning()
        }
        busy = false
    }
}
