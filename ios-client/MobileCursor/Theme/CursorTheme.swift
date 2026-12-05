import SwiftUI

/// Design tokens inspired by cursor.com — black, tight, sharp, product-grade.
enum CursorTheme {
    static let bg = Color(red: 0.0, green: 0.0, blue: 0.0)
    static let bgElevated = Color(red: 0.078, green: 0.078, blue: 0.078) // #141414
    static let bgInput = Color(red: 0.05, green: 0.05, blue: 0.05)
    static let border = Color.white.opacity(0.10)
    static let borderStrong = Color.white.opacity(0.16)
    static let text = Color(red: 0.93, green: 0.93, blue: 0.93)
    static let textSecondary = Color(red: 0.55, green: 0.55, blue: 0.55)
    static let textMuted = Color(red: 0.40, green: 0.40, blue: 0.40)
    static let accent = Color(red: 0.96, green: 0.31, blue: 0.0) // Cursor orange
    static let accentSoft = Color(red: 0.96, green: 0.31, blue: 0.0).opacity(0.14)
    static let danger = Color(red: 1.0, green: 0.42, blue: 0.32)
    static let success = Color(red: 0.22, green: 0.85, blue: 0.50)
    static let radius: CGFloat = 12
    static let radiusSm: CGFloat = 8
    static let spring = Animation.easeOut(duration: 0.18)
}

struct CursorBackground: View {
    var body: some View {
        ZStack {
            CursorTheme.bg.ignoresSafeArea()
            // faint top spotlight like cursor.com hero
            RadialGradient(
                colors: [Color.white.opacity(0.06), .clear],
                center: .top,
                startRadius: 20,
                endRadius: 420
            )
            .ignoresSafeArea()
        }
    }
}

struct CursorCard<Content: View>: View {
    var padding: CGFloat = 14
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(CursorTheme.bgElevated)
            .clipShape(RoundedRectangle(cornerRadius: CursorTheme.radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: CursorTheme.radius, style: .continuous)
                    .strokeBorder(CursorTheme.border, lineWidth: 1)
            )
    }
}

struct CursorFieldStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.system(size: 15, weight: .regular, design: .default))
            .foregroundStyle(CursorTheme.text)
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .background(CursorTheme.bgInput)
            .clipShape(RoundedRectangle(cornerRadius: CursorTheme.radiusSm, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: CursorTheme.radiusSm, style: .continuous)
                    .strokeBorder(CursorTheme.border, lineWidth: 1)
            )
    }
}

struct CursorPrimaryButtonStyle: ButtonStyle {
    var enabled: Bool = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(enabled ? Color.black : CursorTheme.textMuted)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .background(
                RoundedRectangle(cornerRadius: CursorTheme.radiusSm, style: .continuous)
                    .fill(enabled ? CursorTheme.text : CursorTheme.bgElevated)
            )
            .overlay(
                RoundedRectangle(cornerRadius: CursorTheme.radiusSm, style: .continuous)
                    .strokeBorder(CursorTheme.borderStrong, lineWidth: 1)
            )
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(CursorTheme.spring, value: configuration.isPressed)
    }
}

struct GlassCard<Content: View>: View {
    var padding: CGFloat = 14
    @ViewBuilder var content: () -> Content
    var body: some View { CursorCard(padding: padding, content: content) }
}

struct GlassButtonStyle: ButtonStyle {
    var tint: Color = CursorTheme.accent
    func makeBody(configuration: Configuration) -> some View {
        CursorPrimaryButtonStyle(enabled: true).makeBody(configuration: configuration)
    }
}

enum Haptics {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
}
