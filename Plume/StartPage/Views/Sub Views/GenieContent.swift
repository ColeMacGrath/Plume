import SwiftUI

/// The single image sent to the genie shader.
struct GenieContent: View {
    /// The chosen pin and its optional approved picture.
    let trip: ShelfTrip

    var body: some View {
        if let picture = trip.picture {
            Image(nsImage: picture).resizable()
        } else {
            ZStack {
                Rectangle().fill(trip.pin.color.gradient)
                if let image = trip.pin.image {
                    Image(decorative: image, scale: 1)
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
