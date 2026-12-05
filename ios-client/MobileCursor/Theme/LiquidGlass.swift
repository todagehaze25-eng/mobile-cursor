import SwiftUI

/// Back-compat alias — real tokens live in `CursorTheme`.
enum LiquidGlass {
    static let corner: CGFloat = CursorTheme.radius
    static let spring = CursorTheme.spring
    static var backgroundGradient: some View { CursorBackground() }
}
