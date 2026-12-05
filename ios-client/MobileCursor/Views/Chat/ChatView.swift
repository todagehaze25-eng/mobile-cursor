import SwiftUI

struct ChatView: View {
    @EnvironmentObject private var appState: AppState
    let chat: Chat

    @State private var messages: [ChatMessage] = []
    @State private var draft = ""
    @State private var showModelSheet = false
    @State private var showWorkspace = false
    @State private var showDiff = false
    @State private var diffText = ""
    @State private var selectedProfileId: String?
    @State private var selectedModel: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(messages) { msg in
                            MessageBubble(message: msg)
                                .id(msg.id)
                        }
                        if let streaming = appState.streamingText[chat.id], !streaming.isEmpty {
                            StreamingBubble(
                                text: streaming,
                                thinking: appState.streamingThinking[chat.id]
                            )
                            .id("streaming")
                        }
                    }
                    .padding()
                }
                .onChange(of: messages.count) { _, _ in
                    withAnimation { proxy.scrollTo(messages.last?.id ?? "streaming", anchor: .bottom) }
                }
                .onChange(of: appState.streamingText[chat.id] ?? "") { _, _ in
                    withAnimation { proxy.scrollTo("streaming", anchor: .bottom) }
                }
            }

            composer
        }
        .navigationTitle(chat.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    showModelSheet = true
                } label: {
                    Image(systemName: "cpu")
                }
                Button {
                    showWorkspace = true
                } label: {
                    Image(systemName: "folder")
                }
                Button {
                    Task {
                        diffText = (try? await appState.api.gitDiff(chatId: chat.id)) ?? ""
                        showDiff = true
                    }
                } label: {
                    Image(systemName: "doc.text.magnifyingglass")
                }
            }
        }
        .sheet(isPresented: $showModelSheet) {
            ModelPickerSheet(
                profiles: appState.providers,
                selectedProfileId: $selectedProfileId,
                selectedModel: $selectedModel
            )
            .presentationDetents([.medium, .large])
            .presentationBackground(.ultraThinMaterial)
        }
        .sheet(isPresented: $showWorkspace) {
            WorkspaceView(chatId: chat.id)
        }
        .sheet(isPresented: $showDiff) {
            DiffViewer(diff: diffText)
        }
        .task { await reload() }
        .onReceive(NotificationCenter.default.publisher(for: .chatMessagesUpdated)) { note in
            if (note.object as? String) == chat.id {
                Task { await reload() }
            }
        }
        .onAppear {
            selectedProfileId = chat.profileId ?? appState.modelRoles.primaryProfileId
            selectedModel = chat.model ?? appState.modelRoles.primaryModel
        }
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField("Сообщение агенту…", text: $draft, axis: .vertical)
                .lineLimit(1...6)
                .padding(12)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .focused($focused)

            Button {
                send()
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 34))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.cyan)
            }
            .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        draft = ""
        focused = false
        Haptics.tap()
        Task {
            _ = try? await appState.api.sendMessage(
                chatId: chat.id,
                content: text,
                profileId: selectedProfileId,
                model: selectedModel
            )
            var payload: [String: Any] = [
                "chat_id": chat.id,
                "content": text
            ]
            if let selectedProfileId { payload["profile_id"] = selectedProfileId }
            if let selectedModel { payload["model"] = selectedModel }
            appState.websocket.send(type: "chat_message", payload: payload)
        }
    }

    private func reload() async {
        if let list = try? await appState.api.messages(chatId: chat.id) {
            messages = list.filter { $0.role != "system" }
        }
    }
}

struct MessageBubble: View {
    let message: ChatMessage
    @State private var showThinking = false
    @State private var showTools = false

    var body: some View {
        VStack(alignment: message.role == "user" ? .trailing : .leading, spacing: 8) {
            if let thinking = message.thinking, !thinking.isEmpty {
                DisclosureGroup("Мысли модели", isExpanded: $showThinking) {
                    Text(thinking)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(10)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            if let tools = message.toolCalls, !tools.isEmpty {
                DisclosureGroup("Вызов инструментов / MCP", isExpanded: $showTools) {
                    ForEach(Array(tools.enumerated()), id: \.offset) { _, tc in
                        Text(String(describing: tc["name"]?.value ?? "tool"))
                            .font(.caption.monospaced())
                    }
                }
                .padding(10)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            Text(message.content)
                .font(.body)
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(message.role == "user" ? Color.cyan.opacity(0.25) : Color.white.opacity(0.08))
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                )
                .frame(maxWidth: .infinity, alignment: message.role == "user" ? .trailing : .leading)
        }
    }
}

struct StreamingBubble: View {
    let text: String
    let thinking: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let thinking, !thinking.isEmpty {
                Text("Thinking…")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(thinking)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(text + " ▍")
                .padding(12)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
