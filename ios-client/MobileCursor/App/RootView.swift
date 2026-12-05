import SwiftUI

struct RootView: View {
    @EnvironmentObject private var appState: AppState
    @Namespace private var glassNS

    var body: some View {
        ZStack {
            LiquidGlass.backgroundGradient
            if appState.isBootstrapped {
                MainTabView()
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            } else {
                OnboardingVPSView()
                    .transition(.opacity)
            }
        }
        .animation(LiquidGlass.spring, value: appState.isBootstrapped)
        .dismissKeyboardOnTap()
    }
}

struct MainTabView: View {
    @EnvironmentObject private var appState: AppState
    @State private var tab = 0

    var body: some View {
        TabView(selection: $tab) {
            ChatListView()
                .tabItem { Label("Чаты", systemImage: "bubble.left.and.bubble.right.fill") }
                .tag(0)
            SettingsHubView()
                .tabItem { Label("Настройки", systemImage: "slider.horizontal.3") }
                .tag(1)
        }
        .toolbarBackground(.ultraThinMaterial, for: .tabBar)
        .overlay(alignment: .top) {
            if !appState.pendingApprovals.isEmpty {
                ApprovalBanner()
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .overlay(alignment: .topTrailing) {
            connectionChip
                .padding()
        }
    }

    private var connectionChip: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
            Text(label)
                .font(.caption2.weight(.semibold))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial, in: Capsule())
    }

    private var color: Color {
        switch appState.connectionStatus {
        case .connected: return .green
        case .connecting: return .yellow
        case .error: return .orange
        case .disconnected: return .gray
        }
    }

    private var label: String {
        switch appState.connectionStatus {
        case .connected: return "Online"
        case .connecting: return "…"
        case .error: return "Error"
        case .disconnected: return "Offline"
        }
    }
}
