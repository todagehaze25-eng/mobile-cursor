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
    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case host, port, username, password, privateKey
    }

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
                        field("IP / Host", text: $host, field: .host)
                        field("SSH Port", text: $port, field: .port)
                            .keyboardType(.numberPad)
                        field("Username", text: $username, field: .username)
                        Toggle("SSH Private Key", isOn: $useKey)
                            .tint(.cyan)
                            .onChange(of: useKey) { _, _ in
                                focusedField = nil
                                Keyboard.hide()
                            }
                        if useKey {
                            TextEditor(text: $privateKey)
                                .focused($focusedField, equals: .privateKey)
                                .frame(minHeight: 120)
                                .font(.system(.footnote, design: .monospaced))
                                .padding(8)
                                .background(Color.black.opacity(0.2), in: RoundedRectangle(cornerRadius: 12))
                                .overlay(alignment: .topLeading) {
                                    if privateKey.isEmpty {
                                        Text("-----BEGIN OPENSSH PRIVATE KEY-----")
                                            .font(.system(.footnote, design: .monospaced))
                                            .foregroundStyle(.secondary.opacity(0.5))
                                            .padding(16)
                                            .allowsHitTesting(false)
                                    }
                                }
                        } else {
                            SecureField("Password", text: $password)
                                .focused($focusedField, equals: .password)
                                .textContentType(.password)
                                .padding(12)
                                .background(Color.black.opacity(0.2), in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                }

                Button {
                    Keyboard.hide()
                    focusedField = nil
                    Task { await connect() }
                } label: {
                    HStack {
                        if busy { ProgressView().tint(.white) }
                        Text(busy ? "Настройка…" : "Подключить и настроить сервер")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(GlassButtonStyle())
                .disabled(busy || host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                if let errorText {
                    Text(errorText)
                        .foregroundStyle(.orange)
                        .font(.footnote)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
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

                Spacer(minLength: 120)
            }
            .padding()
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .onTapGesture {
                focusedField = nil
                Keyboard.hide()
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .dismissKeyboardOnTap()
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Готово") {
                    focusedField = nil
                    Keyboard.hide()
                }
            }
        }
    }

    private func field(_ title: String, text: Binding<String>, field: Field) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            TextField(title, text: text)
                .focused($focusedField, equals: field)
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

        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHost.isEmpty else {
            errorText = "Укажите IP-адрес или hostname VPS"
            busy = false
            return
        }
        if useKey {
            let key = privateKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else {
                errorText = "Вставьте SSH private key или выключите тумблер и введите пароль"
                busy = false
                return
            }
        } else {
            guard !password.isEmpty else {
                errorText = "Введите пароль root (или включите SSH Private Key)"
                busy = false
                return
            }
        }

        let creds = SSHCredentials(
            host: trimmedHost,
            port: Int(port) ?? 22,
            username: trimmedUser.isEmpty ? "root" : trimmedUser,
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
            errorText = SSHErrorMapper.russian(error)
            Haptics.warning()
        }
        busy = false
    }
}
