import SwiftUI

/// The glass plate with the pinned sites.
struct TouchPlate: View {
    /// The window.
    let stage: Stage
    @Environment(\.colorScheme) private var scheme
    /// The pinned sites.
    let pins: [ShelfPin]
    /// The tab, if one is open.
    let tab: TouchTab?
    /// Where the shelf is.
    let place: TouchShelf.Place
    /// The site under the finger.
    let held: TouchShelf.Held?

    var body: some View {
        let shelf = stage.shelf, layout = TouchShelf.layout(pins.map(\.id), at: place, held: held),
            metrics = place.metrics, plate = layout.plate
        let middle = place.frame.local(CGPoint(x: plate.midX, y: plate.midY))
        GlassDrop(
            frame: DropFrame(middle.x, middle.y, plate.width, plate.height, corner: metrics.hasNames ? 30 : 24),
            tint: stage.glassTint(scheme)
        ) {
            ZStack {
                ForEach(pins) { pin in
                    let center = layout.center(of: pin.id)
                    PinPicture(pin: pin, side: metrics.side)
                        .overlay(alignment: .bottom) {
                            // The same mark as on the Mac. With names there is no room, and the tab strip tells it.
                            if pin.open, !metrics.hasNames {
                                Circle().fill(.primary).frame(width: Theme.status, height: Theme.status)
                                    .offset(y: Theme.compact)
                            }
                        }
                        .overlay(alignment: .bottom) {
                            if metrics.hasNames {
                                Text(pin.name).font(.caption2.weight(.medium)).lineLimit(1)
                                    .frame(width: metrics.step - 6, height: metrics.name)
                                    .offset(y: metrics.name)
                            }
                        }
                        // One without a place, on its way out or past the last line, doesn't show.
                        .opacity(held?.pin == pin.id || center == nil ? 0 : 1)
                        .offset(x: (center?.x ?? plate.midX) - plate.midX, y: (center?.y ?? plate.midY) - plate.midY)
                        .accessibilityHidden(center == nil)
                        .accessibilityElement()
                        .accessibilityLabel(pin.name)
                        .accessibilityValue(pin.open ? Text("Open") : Text("Closed"))
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { stage.openPin(pin) }
                        .accessibilityAction(named: "Edit") { stage.editPin(pin) }
                        .accessibilityAction(named: "Add to split view") {
                            stage.split(with: stage.browser.handle(pin.id))
                        }
                        .accessibilityAction(named: "Move left") { stage.movePin(pin, by: -1) }
                        .accessibilityAction(named: "Move right") { stage.movePin(pin, by: 1) }
                        .accessibilityAction(named: "Remove") { stage.removePin(pin) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect)
            .fingerTouch { finger in
                // A touch on the other start page of a split moves there first.
                if let tab, tab !== stage.browser.tab { stage.focus(tab); shelf.place = place }
                stage.shelfMoved(finger)
            } up: {
                stage.shelfUp($0)
            } lost: {
                stage.shelfLost()
            }
        }
    }
}
