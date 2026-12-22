import SwiftUI

extension View {
    /// The Cancel button for a form in a sheet, which asks before throwing
    /// away edits instead of dropping them on one tap. Also stops a swipe down
    /// from closing the sheet while there's something to lose, which used to
    /// discard a half-entered load without a word.
    func cancelButton(hasChanges: Bool) -> some View {
        modifier(CancelButton(hasChanges: hasChanges))
    }
}

private struct CancelButton: ViewModifier {
    let hasChanges: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var isConfirming = false

    func body(content: Content) -> some View {
        content
            .interactiveDismissDisabled(hasChanges)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if hasChanges {
                            isConfirming = true
                        } else {
                            dismiss()
                        }
                    }
                    .confirmationDialog(
                        "Discard your changes?",
                        isPresented: $isConfirming,
                        titleVisibility: .visible
                    ) {
                        Button("Discard Changes", role: .destructive) { dismiss() }
                        Button("Keep Editing", role: .cancel) {}
                    }
                }
            }
    }
}
