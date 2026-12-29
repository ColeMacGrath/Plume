import SwiftUI

/// A button of the sidebar.
struct MacButton: View {
    /// Its name.
    let title: LocalizedStringKey
    /// Its picture, by its system name.
    let symbol: String
    /// Runs on a tap.
    let action: () -> Void

    /// Creates a button.
    init(_ title: LocalizedStringKey, symbol: String, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.action = action
    }

    var body: some View {
        Button(action: action) { MacSymbol(symbol: symbol) }.buttonStyle(.plain).accessibilityLabel(title)
    }
}

#if DEBUG
    #Preview {
        MacButton("New tab", symbol: "plus", action: {})
    }
#endif
