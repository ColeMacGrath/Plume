import SwiftUI

/// A soft shade behind the words of a start page, so the rest of the background can stay clear.
///
/// It is full where the words are and fades to nothing well before the edges of the window.
struct StartShade: View {
    /// How far it reaches beyond the words on each side.
    static let reach: CGFloat = 260
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        EllipticalGradient(
            stops: Self.stops.map { Gradient.Stop(color: theme.startShade.opacity($0.strength), location: $0.place) },
            center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5
        )
        .accessibilityHidden(true)
        .padding(-Self.reach)
        .allowsHitTesting(false)
    }

    /// Half a wave of a cosine, so no edge shows.
    private static let stops: [(place: Double, strength: Double)] = [
        (0, 1), (0.40, 1), (0.52, 0.90), (0.64, 0.65), (0.76, 0.35), (0.88, 0.10), (1, 0),
    ]
}
