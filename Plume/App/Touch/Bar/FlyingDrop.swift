import SwiftUI

/// The drop that was let go, on its way back into the bar.
struct FlyingDrop: View {
    /// The drop on its way home.
    let flight: Stage.Flight?

    var body: some View {
        if let flight {
            GlassDrop(frame: flight.frame, tint: flight.color) {
                Group {
                    if let letter = flight.letter {
                        Text(verbatim: letter).fontDesign(.rounded)
                    } else {
                        Image(systemName: flight.symbol)
                    }
                }
                .font(.title3.weight(.medium))
                .foregroundStyle(.white)
                .fixedSize()
                .scaleEffect(flight.frame.size.width / 56)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

#if DEBUG
    #Preview {
        FlyingDrop(
            flight: Stage.Flight(frame: DropFrame(120, 200, 52, 52), symbol: "plus", letter: nil, color: .teal))
    }
#endif
