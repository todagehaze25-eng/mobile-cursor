import SwiftUI

struct RootView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        ZStack {
            CursorBackground()
            if appState.isBootstrapped {
                MainTabView()
                    .transition(.opacity)
            } else {
                OnboardingVPSView()
                    .transition(.opacity)
            }
        }
        .animation(CursorTheme.spring, value: appState.isBootstrapped)
        .preferredColorScheme(.dark)
        .onAppear { Keyboard.installTapToDismiss() }
    }
}

struct MainTabView: View {
    @EnvironmentObject private var appState: AppState
    @State private var tab = 0

    var body: some View {
        TabView(selection: $tab) {
            ChatListView()
                .tabItem { Label("Chats", systemImage: "bubble.left.and.bubble.right") }
                .tag(0)
            SettingsHubView()
                .tabItem { Label("Settings", systemImage: "slider.horizontal.3") }
                .tag(1)
        }
        .toolbarBackground(CursorTheme.bgElevated, for: .tabBar)
        .toolbarColorScheme(.dark, for: .tabBar)
        .overlay(alignment: .top) {
            if !appState.pendingApprovals.isEmpty {
                ApprovalBanner()
                    .padding(.top, 8)
            }
        }
        .overlay(alignment: .topTrailing) {
            connectionChip.padding(12)
        }
        .onAppear { Keyboard.installTapToDismiss() }
    }

    private var connectionChip: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(label)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(CursorTheme.textSecondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(CursorTheme.bgElevated)
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(CursorTheme.border, lineWidth: 1))
    }

    private var color: Color {
        switch appState.connectionStatus {
        case .connected: return CursorTheme.success
        case .connecting: return .yellow
        case .error: return CursorTheme.danger
        case .disconnected: return CursorTheme.textMuted
        }
    }

    private var label: String {
        switch appState.connectionStatus {
        case .connected: return "online"
        case .connecting: return "…"
        case .error: return "error"
        case .disconnected: return "offline"
        }
    }
}
