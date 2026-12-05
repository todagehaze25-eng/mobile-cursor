import SwiftUI

struct ProvidersSettingsView: View {
    @EnvironmentObject private var appState: AppState
    @State private var showAdd = false

    var body: some View {
        List {
            Section("Роли моделей") {
                rolePicker(title: "Основная (Coder)", profile: $appState.modelRoles.primaryProfileId, model: $appState.modelRoles.primaryModel)
                rolePicker(title: "Фоновая (сжатие/заголовки)", profile: $appState.modelRoles.backgroundProfileId, model: $appState.modelRoles.backgroundModel)
                Button("Сохранить роли") {
                    Task {
                        _ = try? await appState.api.setModelRoles(appState.modelRoles)
                        Haptics.success()
                    }
                }
            }
            Section("Профили API") {
                ForEach(appState.providers) { profile in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(profile.name).font(.headline)
                        Text("\(profile.protocolType.title) · \(profile.baseURL)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("Моделей: \(profile.models.count)")
                            .font(.caption2)
                        Button("Автозагрузка /v1/models") {
                            Task {
                                _ = try? await appState.api.refreshModels(profileId: profile.id)
                                await appState.refreshProviders()
                            }
                        }
                        .font(.caption)
                    }
                    .padding(.vertical, 4)
                }
                Button {
                    showAdd = true
                } label: {
                    Label("Добавить профиль", systemImage: "plus")
                }
            }
        }
        .navigationTitle("Провайдеры")
        .sheet(isPresented: $showAdd) {
            AddProviderView()
                .environmentObject(appState)
        }
        .task { await appState.refreshProviders() }
    }

    private func rolePicker(title: String, profile: Binding<String?>, model: Binding<String?>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.weight(.semibold))
            Picker("Профиль", selection: profile) {
                Text("—").tag(Optional<String>.none)
                ForEach(appState.providers) { p in
                    Text(p.name).tag(Optional(p.id))
                }
            }
            let models = appState.providers.first(where: { $0.id == profile.wrappedValue })?.models ?? []
            Picker("Модель", selection: model) {
                Text("—").tag(Optional<String>.none)
                ForEach(models, id: \.self) { m in
                    Text(m).tag(Optional(m))
                }
            }
        }
    }
}

struct AddProviderView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var protocolType: ProtocolType = .openai_compat
    @State private var baseURL = "https://openrouter.ai/api/v1"
    @State private var apiKey = ""
    @State private var headersJSON = "{}"

    var body: some View {
        NavigationStack {
            Form {
                TextField("Название", text: $name)
                Picker("Протокол", selection: $protocolType) {
                    ForEach(ProtocolType.allCases) { p in
                        Text(p.title).tag(p)
                    }
                }
                TextField("Base URL", text: $baseURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("API Key", text: $apiKey)
                TextField("Custom Headers (JSON)", text: $headersJSON)
                    .font(.footnote.monospaced())
            }
            .navigationTitle("Новый профиль")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Создать") {
                        Task {
                            let headers = (try? JSONDecoder().decode([String: String].self, from: Data(headersJSON.utf8))) ?? [:]
                            _ = try? await appState.api.createProvider(
                                name: name,
                                protocolType: protocolType,
                                baseURL: baseURL,
                                apiKey: apiKey,
                                headers: headers
                            )
                            await appState.refreshProviders()
                            dismiss()
                        }
                    }
                    .disabled(name.isEmpty || baseURL.isEmpty)
                }
            }
        }
    }
}
