import SwiftUI

/// One action in the strip.
struct StripIcon: View {
    /// The action.
    let item: StripItem
    /// Whether it stands on colored glass, where a red symbol could not be read.
    var isOnColor = false

    var body: some View {
        if let tab = item.tab {
            TouchIcon(tab: tab, side: 26)
        } else if let letter = item.letter {
            LetterIcon(letter: letter, color: item.color ?? .gray, side: 26)
        } else {
            Image(systemName: item.symbol)
                .font(.title3.weight(.medium))
                .foregroundStyle(item.isDestructive && !isOnColor ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
        }
    }
}

#if DEBUG
    #Preview {
        StripIcon(item: StripItem(action: .newTab, title: "New tab", symbol: "plus")).padding()
    }
#endif
