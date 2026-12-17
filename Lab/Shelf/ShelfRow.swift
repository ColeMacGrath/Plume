import SwiftUI

/// The interactive shelf row of icons that magnify smoothly under the pointer or keyboard focus.
///
/// The row acts as a single Tab stop. Left and Right arrow keys move across icons with a visible focus ring, and Return or
/// Space opens the focused site.
struct ShelfRow: View {
    /// State and input handler for the shelf.
    let model: ShelfModel
    /// Focus binding shared with the enclosing shelf window so keyboard focus and launch previews stay aligned.
    var isFocused: FocusState<Bool>.Binding

    /// Total space reserved for the shelf, including room for the largest icon and its floating title.
    static let size = CGSize(width: 748, height: 176)
    /// Height of the translucent plate behind the icons, in points.
    static let plateHeight = 100.0
    /// Distance between the bottom of the icons and the bottom of the plate, in points.
    static let floor = 21.0

    var body: some View {
        // Only the views inside TimelineView redraw per frame. At rest the schedule is paused so zero frames run.
        TimelineView(.animation(paused: !model.isMoving)) { context in
            let _ = model.settledRevision
            let moment = model.isMoving ? context.date : .distantFuture
            ShelfIcons(
                layout: model.layout(at: moment),
                sites: model.sites,
                largest: model.tuning.largest,
                nameOpacity: model.motion.state(at: moment).growth,
                pressed: model.pressed,
                chosen: model.chosen,
                open: model.open)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .contentShape(.rect)
        .onContinuousHover { phase in
            switch phase {
            case .active(let place):
                if model.point(at: place), isFocused.wrappedValue {
                    isFocused.wrappedValue = false
                }
            case .ended:
                model.point(at: nil)
            }
        }
        // While the mouse button is down, macOS reports a drag instead of hover; resolve the clicked icon on release.
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if isFocused.wrappedValue { isFocused.wrappedValue = false }
                    model.press(at: value.location)
                }
                .onEnded { model.release(at: $0.location) }
        )
        .focusable()
        .focusEffectDisabled()
        .focused(isFocused)
        .onChange(of: isFocused.wrappedValue) {
            model.focus(isFocused.wrappedValue)
        }
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
            model.move(by: press.key == .leftArrow ? -1 : 1)
            return .handled
        }
        .onKeyPress(keys: [.return, .space], phases: .down) { _ in
            guard let chosen = model.chosen else { return .ignored }
            model.open(chosen)
            return .handled
        }
        .onDisappear { model.stop() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: "Favorites"))
    }
}
