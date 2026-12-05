import SwiftUI

struct SettingsHubView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        NavigationStack {
            List {
                Section("Сервер") {
                    NavigationLink("VPS Сервер") { VPSSettingsView() }
                    if let res = appState.resources {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(res.hostname).font(.headline)
                            metric("CPU", value: res.cpuPercent, suffix: "%")
                            metric("RAM", value: res.ram.percent, suffix: "%")
                            metric("Swap", value: res.swap.percent, suffix: "%")
                            metric("Disk", value: res.disk.percent, suffix: "%")
                        }
                        .padding(.vertical, 4)
                    }
                }
                Section("ИИ") {
                    NavigationLink("Провайдеры и API") { ProvidersSettingsView() }
                    NavigationLink("Каталог MCP") { MCPSettingsView() }
                }
                Section("О приложении") {
                    Text("Mobile Cursor 1.0")
                    Text("Работа агента продолжается на VPS даже при закрытии приложения. Dynamic Island показывает минуты работы и галочку по завершении.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .scrollContentBackground(.hidden)
            .navigationTitle("Настройки")
            .task { await appState.refreshResources() }
            .refreshable { await appState.refreshAll() }
        }
    }

    private func metric(_ name: String, value: Double, suffix: String) -> some View {
        HStack {
            Text(name).font(.caption).foregroundStyle(.secondary)
            Spacer()
            Text("\(Int(value))\(suffix)")
                .font(.caption.monospacedDigit().weight(.semibold))
            ProgressView(value: min(max(value / 100.0, 0), 1))
                .tint(.cyan)
                .frame(width: 80)
        }
    }
}
