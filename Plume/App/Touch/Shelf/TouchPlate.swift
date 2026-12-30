import SwiftUI

/// The glass plate with the pinned sites.
struct TouchPlate: View {
    /// The window.
    let stage: Stage
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var still
    /// The pinned sites.
    let pins: [ShelfPin]
    /// The tab, if one is open.
    let tab: TouchTab?
    /// Where the shelf is.
    let place: TouchShelf.Place
    /// The site under the finger.
    let held: TouchShelf.Held?

    var body: some View {
        let shelf = stage.shelf,
            layout = TouchShelf.layout(pins.map(\.id), at: place, held: held, page: shelf.page),
            metrics = place.metrics, plate = layout.plate
        let middle = place.frame.local(CGPoint(x: plate.midX, y: plate.midY))
        GlassDrop(
            frame: DropFrame(middle.x, middle.y, plate.width, plate.height, corner: metrics.hasNames ? 30 : 24),
            tint: stage.glassTint(scheme)
        ) {
            // The page that leaves and the one that comes in are here together for a moment.
            ZStack {
                ZStack {
                    ForEach(shown(layout)) { pin in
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
                            // One without a place, on its way out or on another page, doesn't show.
                            .opacity(held?.pin == pin.id || center == nil ? 0 : 1)
                            .offset(
                                x: (center?.x ?? plate.midX) - plate.midX, y: (center?.y ?? plate.midY) - plate.midY
                            )
                            .accessibilityHidden(center == nil)
                            .accessibilityElement()
                            .accessibilityLabel(pin.name)
                            // Two pins can have the same name, so the site comes with it.
                            .accessibilityValue(Text(verbatim: described(pin)))
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction { stage.openPin(pin) }
                            .accessibilityActions {
                                if pin.editable { Button("Edit") { stage.editPin(pin) } }
                            }
                            .accessibilityAction(named: "Add to split view") {
                                stage.split(with: stage.browser.handle(pin.id))
                            }
                            .accessibilityAction(named: "Move left") { stage.movePin(pin, by: -1) }
                            .accessibilityAction(named: "Move right") { stage.movePin(pin, by: 1) }
                            .accessibilityAction(named: "Remove") { stage.removePin(pin) }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .id(layout.page)
                .transition(
                    still
                        ? AnyTransition(OpacityTransition())
                        : AnyTransition(PushTransition(edge: shelf.turnsForward ? .trailing : .leading)))
            }
            .modifier(ClipsPages(isOn: layout.pages > 1, corner: metrics.hasNames ? 30 : 24))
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
            .accessibilityElement(children: .contain)
            .accessibilityScrollAction { edge in
                switch edge {
                case .trailing: stage.turnShelf(by: 1)
                case .leading: stage.turnShelf(by: -1)
                default: break
                }
            }
        }
    }

    private func described(_ pin: ShelfPin) -> String {
        let state = pin.open ? String(localized: "Open") : String(localized: "Closed")
        return pin.site + ", " + state
    }

    /// The sites of this page, with the one that just left it under the finger.
    private func shown(_ layout: TouchShelfLayout) -> [ShelfPin] {
        guard layout.pages > 1 else { return pins }
        let page = Set(layout.pins)
        return pins.filter { page.contains($0.id) }
    }
}

/// Keeps a page that comes in or leaves inside the glass.
///
/// A shelf with one page needs no edge.
private struct ClipsPages: ViewModifier {
    let isOn: Bool
    let corner: CGFloat

    func body(content: Content) -> some View {
        if isOn { content.clipShape(.rect(cornerRadius: corner)) } else { content }
    }
}
