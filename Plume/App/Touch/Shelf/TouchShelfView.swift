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

    var body: some View {
        let shelf = stage.shelf, pins = stage.pins, isInUse = tab === stage.browser.tab,
            held = isInUse && shelf.held?.mode != .back ? shelf.held : nil,
            place = TouchShelf.Place(frame: frame, metrics: metrics, rows: most)
        GlassEffectContainer(spacing: Feel.openSpacing) {
            ZStack {
                if pins.isEmpty {
                    if stage.browser.space.isPrivate {
                        Text("Plume forgets these pages and their data when you close them. Files you save stay.")
                            .font(.callout)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: 360)
                    } else {
                        Text("Sites you pin appear here").foregroundStyle(.secondary)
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
            if isInUse, let farewell = shelf.farewell {
                PuffCloud(start: farewell.start, radius: 72) {
                    if shelf.farewell?.id == farewell.id { shelf.farewell = nil }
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
        .onChange(of: isInUse ? place : nil, initial: true) { _, place in if let place { shelf.place = place } }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .task { await PuffShader.prepare() }
    }
}

extension CGRect {
    /// A point of the stage inside this rectangle.
    func local(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x - minX, y: point.y - minY) }
}
