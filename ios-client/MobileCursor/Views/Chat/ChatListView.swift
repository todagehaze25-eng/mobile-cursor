import SwiftUI

struct ChatListView: View {
    @EnvironmentObject private var appState: AppState
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(appState.chats) { chat in
                        Button {
                            Haptics.tap()
                            path.append(chat)
                        } label: {
                            ChatRow(chat: chat)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding()
            }
            .navigationTitle("Mobile Cursor")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task {
                            Haptics.tap()
                            if let chat = try? await appState.api.createChat() {
                                await appState.refreshChats()
                                path.append(chat)
                            }
                        }
                    } label: {
                        Image(systemName: "plus")
                            .foregroundStyle(CursorTheme.text)
                            .padding(8)
                            .background(CursorTheme.bgElevated, in: Circle())
                            .overlay(Circle().strokeBorder(CursorTheme.border, lineWidth: 1))
                    }
                }
            }
            .navigationDestination(for: Chat.self) { chat in
                ChatView(chat: chat)
            }
            .refreshable { await appState.refreshChats() }
            .background(CursorTheme.bg.ignoresSafeArea())
            .onTapGesture { Keyboard.hide() }
        }
    }
}

struct ChatRow: View {
    let chat: Chat

    var body: some View {
        GlassCard {
            HStack(spacing: 14) {
                statusBadge
                VStack(alignment: .leading, spacing: 4) {
                    Text(chat.title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    HStack(spacing: 8) {
                        Text(chat.statusLabel)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(statusColor)
                        if let model = chat.model {
                            Text("·")
                                .foregroundStyle(.secondary)
                            Text(model)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var statusColor: Color {
        switch chat.status {
        case "running": return .cyan
        case "tests_ok": return .green
        case "error": return .orange
        case "sleeping": return .secondary
        default: return .blue
        }
    }

    private var statusBadge: some View {
        ZStack {
            Circle()
                .fill(statusColor.opacity(0.2))
                .frame(width: 42, height: 42)
            Image(systemName: chat.status == "running" ? "sparkles" : "bubble.left.fill")
                .foregroundStyle(statusColor)
        }
    }
}
