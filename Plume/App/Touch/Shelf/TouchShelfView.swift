import SwiftUI

/// The saved sites of the start page on one glass plate.
///
/// It moves like the strip of the touch bar.
struct TouchShelfView: View {
    /// The window.
    let stage: Stage
    /// The tab, if one is open.
    let tab: TouchTab?
    /// The sizes of the shelf.
    let metrics: ShelfMetrics
    /// The most lines that fit.
    let most: Int
    @State private var frame = CGRect.zero
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let shelf = stage.shelf, pins = stage.pins, isInUse = tab === stage.browser.tab,
            held = isInUse && shelf.held?.mode != .back ? shelf.held : nil,
            place = TouchShelf.Place(frame: frame, metrics: metrics, rows: most),
            layout = TouchShelf.layout(pins.map(\.id), at: place, held: nil, page: shelf.page)
        VStack(spacing: 0) {
            glass(pins, held: held, place: place, farewell: isInUse ? shelf.farewell : nil)
            if layout.pages > 1 { ShelfDots(page: layout.page, pages: layout.pages) { stage.turnShelf(by: $0) } }
        }
        .onChange(of: isInUse ? place : nil, initial: true) { _, place in if let place { shelf.place = place } }
        .onChange(of: stage.browser.space.id) { shelf.page = 0 }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        // Only the shelf in use can lose a pin, and with Reduce Motion the pin just fades.
        .task(id: isInUse && !pins.isEmpty && !still) {
            if isInUse, !pins.isEmpty, !still { await PuffShader.prepare() }
        }
    }

    private func glass(
        _ pins: [ShelfPin], held: TouchShelf.Held?, place: TouchShelf.Place, farewell: ShelfFarewell?
    ) -> some View {
        GlassEffectContainer(spacing: Feel.openSpacing) {
            ZStack {
                if pins.isEmpty {
                    if stage.browser.space.isPrivate {
                        Text("Plume forgets these pages and their data when you close them. Files you save stay.")
                            .font(.callout)
                            .multilineTextAlignment(.center)
                            .muted()
                            .frame(maxWidth: 360)
                    } else {
                        Text("Sites you pin appear here").muted()
                    }
                } else {
                    TouchPlate(stage: stage, pins: pins, tab: tab, place: place, held: held)
                    TouchKey(stage: stage, pins: pins, place: place, held: held)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(
                height: CGFloat(
                    min(most, TouchShelfLayout.lines(count: pins.count, width: frame.width, metrics: metrics)))
                    * metrics.row)
        }
        .overlay {
            if let farewell {
                PuffCloud(start: farewell.start, radius: 72) {
                    if stage.shelf.farewell?.id == farewell.id { stage.shelf.farewell = nil }
                } icon: {
                    PinPicture(pin: farewell.pin, side: 60)
                }
                .position(frame.local(farewell.center))
                .id(farewell.id)
            }
        }
        .onGeometryChange(for: CGRect.self) {
            $0.frame(in: .named(StageView.space))
        } action: {
            frame = $0
        }
    }
}

extension CGRect {
    /// A point of the stage inside this rectangle.
    func local(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x - minX, y: point.y - minY) }
}

#if DEBUG
    #Preview("Touch") {
        TouchPreview(sites: [], pins: 7) {
            TouchShelfView(stage: $0, tab: $0.browser.tab, metrics: .touch, most: 3)
        }
    }
    #Preview("Mac") {
        TouchPreview(sites: [], pins: 40) {
            TouchShelfView(stage: $0, tab: $0.browser.tab, metrics: .mac, most: 2)
        }
    }
    #Preview("Empty") {
        TouchPreview(sites: []) {
            TouchShelfView(stage: $0, tab: $0.browser.tab, metrics: .touch, most: 3)
        }
    }
#endif
