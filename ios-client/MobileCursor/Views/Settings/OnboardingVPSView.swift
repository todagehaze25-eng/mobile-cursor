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
        ZStack {
            CursorBackground()

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    formCard
                    connectButton

                    if let errorText {
                        errorBanner(errorText)
                    }

                    if !appState.bootstrapLog.isEmpty {
                        logCard
                    }

                    KeyboardDismissSpacer(minHeight: 320)
                }
                .padding(.horizontal, 20)
                .padding(.top, 28)
                .padding(.bottom, 40)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .onAppear { Keyboard.installTapToDismiss() }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") {
                    focusedField = nil
                    Keyboard.hide()
                }
                .foregroundStyle(CursorTheme.text)
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "chevron.left.forwardslash.chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(CursorTheme.accent)
                Text("MOBILE CURSOR")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .tracking(1.2)
                    .foregroundStyle(CursorTheme.textSecondary)
            }
            Text("Connect your VPS")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(CursorTheme.text)
            Text("Чистый Ubuntu 22.04/24.04 — агент поставится сам по SSH.")
                .font(.system(size: 14))
                .foregroundStyle(CursorTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onTapGesture { dismissFocus() }
    }

    private var formCard: some View {
        CursorCard(padding: 14) {
            VStack(alignment: .leading, spacing: 12) {
                labeled("IP / Host") {
                    TextField("203.0.113.10", text: $host)
                        .focused($focusedField, equals: .host)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.ASCIICapable)
                        .modifier(CursorFieldStyle())
                }
                HStack(spacing: 10) {
                    labeled("Port") {
                        TextField("22", text: $port)
                            .focused($focusedField, equals: .port)
                            .keyboardType(.numberPad)
                            .modifier(CursorFieldStyle())
                    }
                    .frame(maxWidth: 100)
                    labeled("User") {
                        TextField("root", text: $username)
                            .focused($focusedField, equals: .username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .modifier(CursorFieldStyle())
                    }
                }

                Divider().overlay(CursorTheme.border)

                HStack {
                    Text("Auth")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(CursorTheme.textSecondary)
                    Spacer()
                    authPicker
                }

                if useKey {
                    labeled("Private key (PEM)") {
                        TextEditor(text: $privateKey)
                            .focused($focusedField, equals: .privateKey)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(CursorTheme.text)
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 110)
                            .padding(10)
                            .background(CursorTheme.bgInput)
                            .clipShape(RoundedRectangle(cornerRadius: CursorTheme.radiusSm, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: CursorTheme.radiusSm, style: .continuous)
                                    .strokeBorder(CursorTheme.border, lineWidth: 1)
                            )
                    }
                } else {
                    labeled("Password") {
                        SecureField("••••••••", text: $password)
                            .focused($focusedField, equals: .password)
                            .textContentType(.password)
                            .modifier(CursorFieldStyle())
                    }
                }
            }
        }
    }

    private var authPicker: some View {
        HStack(spacing: 0) {
            authChip("Password", selected: !useKey) {
                useKey = false
                dismissFocus()
            }
            authChip("SSH Key", selected: useKey) {
                useKey = true
                dismissFocus()
            }
        }
        .background(CursorTheme.bgInput)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(CursorTheme.border, lineWidth: 1)
        )
    }

    private func authChip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(selected ? Color.black : CursorTheme.textSecondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(selected ? CursorTheme.text : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var connectButton: some View {
        Button {
            dismissFocus()
            Task { await connect() }
        } label: {
            HStack(spacing: 8) {
                if busy {
                    ProgressView().tint(.black)
                }
                Text(busy ? "Provisioning…" : "Connect & setup server")
            }
        }
        .buttonStyle(CursorPrimaryButtonStyle(enabled: !busy && !host.trimmingCharacters(in: .whitespaces).isEmpty))
        .disabled(busy || host.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    private func errorBanner(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(CursorTheme.danger)
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(CursorTheme.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CursorTheme.danger.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: CursorTheme.radiusSm, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: CursorTheme.radiusSm, style: .continuous)
                .strokeBorder(CursorTheme.danger.opacity(0.35), lineWidth: 1)
        )
    }

    private var logCard: some View {
        CursorCard(padding: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Text("SETUP LOG")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(CursorTheme.textMuted)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(appState.bootstrapLog.suffix(100).enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(line.hasPrefix("ERROR") ? CursorTheme.danger : CursorTheme.textSecondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .frame(maxHeight: 220)
            }
        }
    }

    private func labeled<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(CursorTheme.textMuted)
            content()
        }
    }

    private func dismissFocus() {
        focusedField = nil
        Keyboard.hide()
    }

    private func connect() async {
        busy = true
        errorText = nil
        appState.bootstrapLog = []

        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHost.isEmpty else {
            errorText = "Укажите IP-адрес VPS"
            busy = false
            return
        }
        if useKey {
            guard !privateKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                errorText = "Вставьте SSH private key или переключитесь на Password"
                busy = false
                return
            }
        } else if password.isEmpty {
            errorText = "Введите пароль root"
            busy = false
            return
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
            appState.keychain.saveServerConfig(
                ServerConfig(host: result.host, port: result.port, token: result.token, useTLS: true)
            )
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
