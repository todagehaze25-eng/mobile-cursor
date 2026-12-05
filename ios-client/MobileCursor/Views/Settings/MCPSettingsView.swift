import SwiftUI

struct MCPSettingsView: View {
    @EnvironmentObject private var appState: AppState
    @State private var presets: [MCPPreset] = []
    @State private var jsonConfig = ""
    @State private var showJSON = false
    @State private var envDrafts: [String: String] = [:]

    var body: some View {
        List {
            Section("Установленные") {
                ForEach(appState.mcpServers) { server in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(server.name).font(.headline)
                            Text(server.transport + (server.command.map { " · \($0)" } ?? ""))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { server.enabledGlobal },
                            set: { _ in }
                        ))
                        .labelsHidden()
                        .disabled(true)
                    }
                }
            }
            Section("Пресеты в один тап") {
                ForEach(presets) { preset in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(preset.name).font(.headline)
                        Text(preset.description).font(.caption).foregroundStyle(.secondary)
                        ForEach(preset.envFields, id: \.self) { field in
                            SecureField(field, text: Binding(
                                get: { envDrafts[preset.key + "." + field] ?? "" },
                                set: { envDrafts[preset.key + "." + field] = $0 }
                            ))
                        }
                        Button("Установить") {
                            Task {
                                var env: [String: String] = [:]
                                for f in preset.envFields {
                                    env[f] = envDrafts[preset.key + "." + f] ?? ""
                                }
                                _ = try? await appState.api.installMCPPreset(key: preset.key, env: env)
                                await appState.refreshMCP()
                                Haptics.success()
                            }
                        }
                        .buttonStyle(GlassButtonStyle())
                    }
                    .padding(.vertical, 4)
                }
            }
            Section("JSON конфиг (Cursor / Claude Desktop)") {
                Button("Вставить JSON") { showJSON = true }
            }
        }
        .navigationTitle("MCP")
        .sheet(isPresented: $showJSON) {
            NavigationStack {
                TextEditor(text: $jsonConfig)
                    .font(.system(.footnote, design: .monospaced))
                    .padding()
                    .navigationTitle("MCP JSON")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { showJSON = false } }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Добавить") {
                                Task {
                                    if let data = jsonConfig.data(using: .utf8),
                                       let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                                        _ = try? await appState.api.addMCPFromJSON(obj)
                                        await appState.refreshMCP()
                                        showJSON = false
                                    }
                                }
                            }
                        }
                    }
            }
        }
        .task {
            await appState.refreshMCP()
            presets = (try? await appState.api.mcpPresets()) ?? []
        }
    }
}
