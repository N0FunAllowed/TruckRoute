import SwiftUI

/// A right-aligned amount with the currency symbol in front of it, so "1.85"
/// reads as money rather than a bare number. Goes beside a label, in a
/// `LabeledContent` or an `HStack`: a field whose only label is its
/// placeholder loses it as soon as something is typed.
struct MoneyField: View {
    /// The currency chosen in Settings unless given; Settings passes its own
    /// so the symbol follows the picker as it changes.
    var symbol = Currency.symbol(for: Currency.current)
    let placeholder: String
    @Binding var text: String
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 2) {
            Spacer(minLength: 0)
            if !text.isEmpty {
                Text(symbol)
            }
            // Sized to what's typed, so the symbol sits right against it; the
            // placeholder only counts while there's nothing typed.
            TextField(text.isEmpty ? placeholder : "", text: $text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .fixedSize()
                .focused($isFocused)
        }
        // The field is only as wide as its text; the space beside it starts
        // editing too, as a full-width field would.
        .contentShape(Rectangle())
        .onTapGesture { isFocused = true }
    }
}
