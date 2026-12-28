import SwiftUI

/// The picture of a pinned site on the start page, the same on every device.
///
/// Only the displayed image has rounded corners. The sidebar and sync keep the original artwork.
struct PinPicture: View {
    /// A single, sanitized shelf item.
    let pin: ShelfPin
    /// Current side length in points.
    let side: CGFloat
    /// The room between the image and the edge.
    var inset: CGFloat = 10

    var body: some View {
        Group {
            if let image = pin.image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .clipShape(.rect(cornerRadius: (side - 2 * inset) * 0.225, style: .continuous))
                    .padding(inset)
            } else if let example = pin.example {
                Image(systemName: example.symbol)
                    .foregroundStyle(pin.color)
            } else {
                Text(verbatim: pin.initial).lineLimit(1)
            }
        }
        .font(.system(size: 25 * side / ShelfTuning.compact.rest, weight: .semibold, design: .rounded))
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}

#if DEBUG
    #Preview {
        PinPicture(pin: ShelfPin(id: UUID(), title: nil, site: "birds.example", image: nil, open: true), side: 62)
    }
#endif
