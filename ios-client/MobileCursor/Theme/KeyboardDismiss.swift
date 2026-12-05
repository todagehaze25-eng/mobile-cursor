import SwiftUI

extension View {
    /// Tap empty area / drag scroll → hide keyboard.
    func dismissKeyboardOnTap() -> some View {
        self
            .simultaneousGesture(
                TapGesture().onEnded {
                    UIApplication.shared.sendAction(
                        #selector(UIResponder.resignFirstResponder),
                        to: nil, from: nil, for: nil
                    )
                }
            )
            .scrollDismissesKeyboard(.interactively)
    }
}

enum Keyboard {
    static func hide() {
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder),
            to: nil, from: nil, for: nil
        )
    }
}
