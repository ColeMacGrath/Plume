import SwiftUI

/// The page picture or rounded shelf artwork sent to the genie shader.
struct GenieContent: View {
    /// The chosen pin and its optional approved picture.
    let trip: ShelfTrip

    var body: some View {
        if let picture = trip.picture {
            Image(nsImage: picture).resizable()
        } else {
            ZStack {
                Rectangle().fill(trip.backdrop.gradient)
                if let image = trip.pin.image {
                    PinPicture(pin: trip.pin, side: CGFloat(max(image.width, image.height)), inset: 0)
                } else if let example = trip.pin.example {
                    Image(systemName: example.symbol)
                } else {
                    Text(verbatim: trip.pin.initial)
                }
            }
            .font(Theme.name)
            .foregroundStyle(Theme.tileInk)
            .drawingGroup()
        }
    }
}
