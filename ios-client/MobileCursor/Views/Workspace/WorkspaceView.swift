import SwiftUI

struct WorkspaceView: View {
    @EnvironmentObject private var appState: AppState
    let chatId: String
    @Environment(\.dismiss) private var dismiss

    @State private var entries: [FileEntry] = []
    @State private var selectedPath: String?
    @State private var fileContent = ""
    @State private var shellCommand = ""
    @State private var shellOutput = ""
    @State private var tab = 0

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("", selection: $tab) {
                    Text("Файлы").tag(0)
                    Text("Терминал").tag(1)
                }
                .pickerStyle(.segmented)
                .padding()

                if tab == 0 {
                    fileBrowser
                } else {
                    terminal
                }
            }
            .navigationTitle("Workspace")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
            .task {
                entries = (try? await appState.api.fileTree(chatId: chatId)) ?? []
            }
        }
    }

    private var fileBrowser: some View {
        HStack(spacing: 0) {
            List(entries) { entry in
                Button {
                    Task {
                        if entry.isDir { return }
                        selectedPath = entry.path
                        fileContent = (try? await appState.api.readFile(chatId: chatId, path: entry.path)) ?? ""
                    }
                } label: {
                    Label(entry.path, systemImage: entry.isDir ? "folder.fill" : "doc.text")
                        .font(.caption)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: 180)
            Divider()
            ScrollView {
                Text(fileContent.isEmpty ? "Выберите файл" : fileContent)
                    .font(.system(.footnote, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
        }
    }

    private var terminal: some View {
        VStack(spacing: 8) {
            ScrollView {
                Text(shellOutput.isEmpty ? "$ готово к командам" : shellOutput)
                    .font(.system(.footnote, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
            .background(Color.black.opacity(0.35))
            HStack {
                TextField("npm test / pytest / go test…", text: $shellCommand)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(10)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                Button("Run") {
                    let cmd = shellCommand
                    shellCommand = ""
                    Task {
                        if let (code, out, err) = try? await appState.api.shell(chatId: chatId, command: cmd) {
                            shellOutput += "\n$ \(cmd)\n\(out)\(err)\n[exit \(code)]\n"
                        }
                    }
                }
                .buttonStyle(GlassButtonStyle())
            }
            .padding()
        }
    }
}
