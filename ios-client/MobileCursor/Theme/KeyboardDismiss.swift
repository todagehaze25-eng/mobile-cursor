import SwiftUI
import UIKit

enum Keyboard {
    static func hide() {
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder),
            to: nil, from: nil, for: nil
        )
    }

    /// Install once on the key window — works even over ScrollView / empty space.
    static func installTapToDismiss() {
        DispatchQueue.main.async {
            guard let scene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive })
                    ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
                  let window = scene.windows.first(where: { $0.isKeyWindow }) ?? scene.windows.first
            else { return }

            // Avoid duplicate recognizers
            if window.gestureRecognizers?.contains(where: { $0.name == "mc.tapToDismissKeyboard" }) == true {
                return
            }
            let tap = UITapGestureRecognizer(target: KeyboardTapTarget.shared, action: #selector(KeyboardTapTarget.handleTap))
            tap.name = "mc.tapToDismissKeyboard"
            tap.cancelsTouchesInView = false
            tap.requiresExclusiveTouchType = false
            window.addGestureRecognizer(tap)
        }
    }
}

private final class KeyboardTapTarget: NSObject {
    static let shared = KeyboardTapTarget()
    @objc func handleTap() { Keyboard.hide() }
}

/// Invisible overlay that fills leftover space and dismisses keyboard on tap.
struct KeyboardDismissSpacer: View {
    var minHeight: CGFloat = 240

    var body: some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(minHeight: minHeight)
            .contentShape(Rectangle())
            .onTapGesture { Keyboard.hide() }
    }
}

extension View {
    func dismissKeyboardOnTap() -> some View {
        self
            .simultaneousGesture(TapGesture().onEnded { Keyboard.hide() })
            .scrollDismissesKeyboard(.interactively)
            .onAppear { Keyboard.installTapToDismiss() }
    }
}
