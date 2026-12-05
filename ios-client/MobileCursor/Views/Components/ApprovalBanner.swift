import SwiftUI

struct ApprovalBanner: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        if let approval = appState.pendingApprovals.first {
            GlassCard(padding: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    Label("Требуется подтверждение", systemImage: "exclamationmark.shield.fill")
                        .font(.headline)
                        .foregroundStyle(.orange)
                    Text(approval.reason)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(approval.command)
                        .font(.system(.caption, design: .monospaced))
                        .padding(8)
                        .background(Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
                    HStack {
                        Button("Отклонить") {
                            Task {
                                try? await appState.api.decideApproval(id: approval.id, decision: "rejected")
                                await appState.refreshApprovals()
                                Haptics.warning()
                            }
                        }
                        .buttonStyle(GlassButtonStyle(tint: .orange))
                        Button("Разрешить") {
                            Task {
                                try? await appState.api.decideApproval(id: approval.id, decision: "approved")
                                await appState.refreshApprovals()
                                Haptics.success()
                            }
                        }
                        .buttonStyle(GlassButtonStyle(tint: .green))
                    }
                }
            }
            .padding(.horizontal)
        }
    }
}
