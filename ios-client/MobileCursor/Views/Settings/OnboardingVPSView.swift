import SwiftUI

struct OnboardingVPSView: View {
    @EnvironmentObject private var appState: AppState
    @State private var host = ""
    @State private var port = "22"
    @State private var username = "root"
    @State private var password = ""
    @State private var privateKey = ""
    @State private var useKey = false
    @State private var busy = false
    @State private var errorText: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                VStack(spacing: 8) {
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 44))
                        .foregroundStyle(.cyan)
                    Text("Mobile Cursor")
                        .font(.largeTitle.bold())
                    Text("Подключите чистый Ubuntu VPS — агент развернётся сам.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 40)

                GlassCard {
                    VStack(spacing: 12) {
                        field("IP / Host", text: $host)
                        field("SSH Port", text: $port)
                            .keyboardType(.numberPad)
                        field("Username", text: $username)
                        Toggle("SSH Private Key", isOn: $useKey)
                            .tint(.cyan)
                        if useKey {
                            TextEditor(text: $privateKey)
                                .frame(minHeight: 120)
                                .font(.system(.footnote, design: .monospaced))
                                .padding(8)
                                .background(Color.black.opacity(0.2), in: RoundedRectangle(cornerRadius: 12))
                        } else {
                            SecureField("Password", text: $password)
                                .padding(12)
                                .background(Color.black.opacity(0.2), in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                }

                Button {
                    Task { await connect() }
                } label: {
                    HStack {
                        if busy { ProgressView().tint(.white) }
                        Text(busy ? "Настройка…" : "Подключить и настроить сервер")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(GlassButtonStyle())
                .disabled(busy || host.isEmpty)

                if let errorText {
                    Text(errorText)
                        .foregroundStyle(.orange)
                        .font(.footnote)
                }

                if !appState.bootstrapLog.isEmpty {
                    GlassCard {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 4) {
                                ForEach(Array(appState.bootstrapLog.suffix(80).enumerated()), id: \.offset) { _, line in
                                    Text(line)
                                        .font(.system(.caption2, design: .monospaced))
                                        .foregroundStyle(line.hasPrefix("ERROR") ? .orange : .secondary)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }
                        .frame(maxHeight: 260)
                    }
                }
            }
            .padding()
        }
    }

    private func field(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            TextField(title, text: text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(12)
                .background(Color.black.opacity(0.2), in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private func connect() async {
        busy = true
        errorText = nil
        appState.bootstrapLog = []
        let creds = SSHCredentials(
            host: host.trimmingCharacters(in: .whitespaces),
            port: Int(port) ?? 22,
            username: username,
            password: useKey ? nil : password,
            privateKey: useKey ? privateKey : nil
        )
        do {
            let result = try await appState.ssh.provision(credentials: creds) { line in
                appState.bootstrapLog.append(line)
            }
            let config = ServerConfig(host: result.host, port: result.port, token: result.token, useTLS: true)
            appState.keychain.saveServerConfig(config)
            appState.keychain.saveSSH(SSHCredentialsDTO(
                host: creds.host, port: creds.port, username: creds.username,
                password: creds.password, privateKey: creds.privateKey
            ))
            appState.isBootstrapped = true
            await appState.bootstrapSession()
            Haptics.success()
        } catch {
            errorText = error.localizedDescription
            Haptics.warning()
        }
        busy = false
    }
}
