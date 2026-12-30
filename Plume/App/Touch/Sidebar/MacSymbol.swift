import SwiftUI

/// A symbol with the size of a button in the sidebar.
struct MacSymbol: View {
    /// Its picture, by its system name.
    let symbol: String
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Image(systemName: symbol).font(.body.weight(.medium)).opacity(isEnabled ? 1 : 0.35).frame(width: 44, height: 44)
            .contentShape(.rect)
    }
}

#if DEBUG
    #Preview {
        MacSymbol(symbol: "plus")
    }
#endif
