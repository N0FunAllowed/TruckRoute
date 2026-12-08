import SwiftUI
import UIKit

extension View {
    /// Puts a Done button above the keyboard and lets a drag down the form
    /// close it too.
    ///
    /// The number pad used for money has no return key, and multi-line notes
    /// fields use return for a new line, so without this there was no way to
    /// put the keyboard away once it was up.
    func keyboardDoneButton() -> some View {
        modifier(KeyboardDoneButton())
    }
}

/// Built by hand rather than with `ToolbarItemGroup(placement: .keyboard)`:
/// that placement didn't show up at all on current iOS, leaving the number
/// pad with no way out. This watches the keyboard itself and pins a bar to
/// its top edge while it's up.
private struct KeyboardDoneButton: ViewModifier {
    @State private var isKeyboardUp = false

    func body(content: Content) -> some View {
        content
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if isKeyboardUp {
                    HStack {
                        Spacer()
                        Button("Done", action: dismissKeyboard)
                            .fontWeight(.semibold)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 10)
                    }
                    .background(.bar)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                isKeyboardUp = true
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                isKeyboardUp = false
            }
    }

    /// Ends editing in whichever field has focus, without each form having to
    /// track its fields by hand.
    private func dismissKeyboard() {
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder),
            to: nil,
            from: nil,
            for: nil
        )
    }
}
