import SwiftUI

/// The drop that was let go, on its way back into the bar.
struct FlyingDrop: View {
    /// The drop on its way home.
    let flight: Stage.Flight?

    var body: some View {
        if let flight {
            GlassDrop(frame: flight.frame, tint: flight.color) {
                Image(systemName: flight.symbol)
                    .font(.title3.weight(.medium))
                    .foregroundStyle(.white)
                    .scaleEffect(flight.frame.size.width / 56)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}
