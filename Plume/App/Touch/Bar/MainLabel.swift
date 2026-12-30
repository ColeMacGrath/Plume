import SwiftUI

/// The symbol and words on the main button.
struct MainLabel: View {
    /// The symbol and words.
    let label: Stage.Label
    /// Whether the bar is the small address.
    let isPill: Bool

    var body: some View {
        HStack(spacing: isPill ? 0 : 7) {
            Image(systemName: label.symbol)
                .font(.subheadline.weight(.semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: isPill ? 0 : 20)
                .opacity(isPill ? 0 : 1)
            Text(label.text)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .truncationMode(label.isSite ? .head : .tail)
                .minimumScaleFactor(0.75)
                .contentTransition(.identity)
        }
        .scaleEffect(isPill ? 0.87 : 1)
        .padding(.horizontal, isPill ? 4 : 14)
    }
}

#if DEBUG
    #Preview {
        VStack {
            MainLabel(label: .init(symbol: "lock.fill", text: "birds.example", isSite: true), isPill: false)
            MainLabel(label: .init(symbol: "lock.fill", text: "birds.example", isSite: true), isPill: true)
        }
    }
#endif
