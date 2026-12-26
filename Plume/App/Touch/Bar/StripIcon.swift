import SwiftUI

/// One action in the strip.
struct StripIcon: View {
    /// The action.
    let item: StripItem

    var body: some View {
        if let tab = item.tab {
            TouchIcon(tab: tab, side: 26)
        } else if let letter = item.letter {
            LetterIcon(letter: letter, color: item.color ?? .gray, side: 26)
        } else {
            Image(systemName: item.symbol)
                .font(.title3.weight(.medium))
                .foregroundStyle(item.isDestructive ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
        }
    }
}
