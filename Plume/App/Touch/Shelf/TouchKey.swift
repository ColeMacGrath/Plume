import SwiftUI

/// The site under the finger, out of the plate like a keyboard key, or in the air.
struct TouchKey: View {
    /// The window.
    let stage: Stage
    /// The pinned sites.
    let pins: [ShelfPin]
    /// Where the shelf is.
    let place: TouchShelf.Place
    /// The site under the finger.
    let held: TouchShelf.Held?
    @Environment(\.colorScheme) private var scheme
    /// Keeps the last touch, so its words don't vanish while the key goes back in.
    @State private var last: TouchShelf.Held?

    var body: some View {
        let layout = TouchShelf.layout(pins.map(\.id), at: place, held: nil, page: stage.shelf.page)
        if let shown = held ?? last, let pin = pins.first(where: { $0.id == shown.pin }) {
            // A site carried to another page has no place on this one yet.
            let slot = layout.center(of: pin.id) ?? CGPoint(x: layout.plate.midX, y: layout.plate.midY)
            let key = held.map { stage.shelfKey($0) } ?? DropFrame(slot.x, slot.y, 40, 40),
                center = place.frame.local(key.center)
            GlassDrop(
                frame: DropFrame(center.x, center.y, key.size.width, key.size.height, corner: key.corner),
                tint: tint(held)
            ) {
                VStack(spacing: 5) {
                    if shown.isEditing {
                        Image(systemName: "pencil").font(.title2.weight(.semibold)).frame(height: 34)
                    } else {
                        // The key is only tall enough for the image, not for the room around it.
                        PinPicture(pin: pin, side: isLoose(shown) ? 60 : 50, inset: isLoose(shown) ? 8 : 6)
                            .frame(height: isLoose(shown) ? 50 : 34)
                    }
                    if !isLoose(shown) {
                        Text(verbatim: words(shown, pin: pin))
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                            .padding(.horizontal, 10)
                    }
                }
                .foregroundStyle(.white)
                .opacity(held == nil ? 0 : 1)
                .scaleEffect(held == nil ? 0.5 : 1)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: held?.pin, initial: true) { remember() }
            .onChange(of: held?.mode) { remember() }
            .onChange(of: held?.isEditing) { remember() }
        } else {
            Color.clear.allowsHitTesting(false).onChange(of: held?.pin) { remember() }
        }
    }

    /// Only the picture follows the finger, without words.
    private func isLoose(_ held: TouchShelf.Held) -> Bool { held.mode == .lifted || held.mode == .moving }

    private func words(_ held: TouchShelf.Held, pin: ShelfPin) -> String {
        if held.isEditing { return String(localized: "Edit") }
        switch held.mode {
        case .removing: return String(localized: "Remove")
        case .splitting(let side): return stage.name(of: side)
        default: return pin.name
        }
    }

    private func remember() {
        if let held { last = held }
    }

    private func tint(_ held: TouchShelf.Held?) -> Color {
        switch held?.mode {
        case .popped, .splitting: stage.browser.space.color
        case .lifted, .moving: stage.readableTint(scheme)
        case .removing: .red
        case .back, nil: stage.glassTint(scheme)
        }
    }
}
