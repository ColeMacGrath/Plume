import SwiftUI

/// A single row of saved sites with keyboard paging and pointer magnification.
struct PinShelf: View {
    /// The window's pins in sidebar order.
    let pins: [ShelfPin]
    /// Whether the window needs a solid surface.
    let opaque: Bool
    /// Where keyboard commands go on the start page.
    var focus: FocusState<StartFocus?>.Binding
    /// Opens a site using the identity of its existing tab.
    let select: (ShelfPin, CGRect) -> Void
    /// The selected pin when returning to the shelf.
    let returning: UUID?
    /// Updates the return destination when the shelf has moved.
    let locate: (CGRect) -> Void

    /// The size and magnification chosen in Settings.
    var tuning = ShelfTuning.compact

    @Environment(\.plumeTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var pointer: CGFloat?
    @State private var cursor = 0

    var body: some View {
        GeometryReader { proxy in
            let space = StartPageView.coordinateSpace
            let width = proxy.size.width
            let capacity = ShelfLayout.capacity(width: width, count: pins.count, tuning: tuning)
            let current = min(cursor, max(0, pins.count - 1))
            let first = current / capacity * capacity
            let end = min(first + capacity, pins.count)
            let group = pins[first..<end]
            let keyboard = focus.wrappedValue == .shelf
            let anchor = ShelfLayout.center(of: current - first, count: group.count, width: width, tuning: tuning)
            let x = pointer ?? anchor
            let highlighted = pointer != nil || keyboard
            let layout = ShelfLayout(
                count: group.count, pointer: x, growth: !still && highlighted ? 1 : 0,
                width: width, tuning: tuning)
            let center = Theme.shelfArea - tuning.plateHeight / 2
            let activate: (UUID) -> Void = { id in
                guard let index = group.firstIndex(where: { $0.id == id }) else { return }
                let icon = layout.icons[index - first]
                let origin = proxy.frame(in: .named(space)).origin
                select(
                    group[index],
                    CGRect(
                        x: origin.x + icon.left, y: origin.y + center - icon.side / 2,
                        width: icon.side, height: icon.side))
            }
            let shape = RoundedRectangle(cornerRadius: Theme.cardRadius)
            ZStack {
                shape.fill(opaque ? theme.field : .clear)
                    .frame(width: layout.plateWidth, height: tuning.plateHeight)
                    .glassEffect(opaque ? .identity : .clear.tint(theme.selected), in: shape)
                    .overlay { shape.strokeBorder(theme.divider) }
                    .position(x: layout.plateLeft + layout.plateWidth / 2, y: center)
                ForEach(group) { pin in
                    if let index = group.firstIndex(where: { $0.id == pin.id }) {
                        let icon = layout.icons[index - first]
                        PinTile(
                            pin: pin, side: icon.side, hitMargin: tuning.gap / 2, focused: keyboard && index == current,
                            select: activate, tuning: tuning
                        )
                        .accessibilityIdentifier("shelf-\(index + 1)")
                        .position(x: icon.center, y: center)
                    }
                }
                if highlighted, let index = layout.index(at: x) {
                    let pin = group[first + index]
                    let half = min(Theme.line / 2, width / 2)
                    Text(verbatim: pin.name)
                        .font(Theme.date)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(width: half * 2)
                        .position(
                            x: min(width - half, max(half, layout.icons[index].center)),
                            y: Theme.shelfArea - tuning.plateHeight - Theme.margin
                        )
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                if pins.count > capacity {
                    HStack {
                        Button("Previous pins", systemImage: "chevron.backward") { cursor = max(0, first - capacity) }
                            .disabled(first == 0)
                        Spacer()
                        Button("Next pins", systemImage: "chevron.forward") { cursor = min(end, pins.count - 1) }
                            .disabled(end == pins.count)
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .position(x: width / 2, y: center)
                }
            }
            .frame(width: width, height: Theme.shelfArea)
            .animation(still ? nil : .smooth(duration: Theme.fade), value: highlighted)
            .animation(still ? nil : .smooth(duration: Theme.questionFade), value: current)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active(let point) = phase, point.y >= Theme.shelfArea - tuning.plateHeight,
                    layout.covers(point.x)
                {
                    pointer = point.x
                } else if pointer != nil {
                    pointer = nil
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Pinned sites")
            .focusable(true, interactions: .edit)
            .focusEffectDisabled()
            .focused(focus, equals: .shelf)
            .onGeometryChange(for: CGRect?.self) { geometry in
                guard let index = group.firstIndex(where: { $0.id == returning }) else { return nil }
                let tile = layout.icons[index - first]
                let origin = geometry.frame(in: .named(space)).origin
                return CGRect(
                    x: origin.x + tile.left, y: origin.y + center - tile.side / 2,
                    width: tile.side, height: tile.side)
            } action: { frame in
                if let frame { locate(frame) }
            }
            .onChange(of: returning, initial: true) {
                if let returning, let index = pins.firstIndex(where: { $0.id == returning }) { cursor = index }
            }
            .onChange(of: keyboard) { if keyboard { pointer = nil } }
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .return, .space, .escape]) { key in
                guard key.modifiers.isDisjoint(with: [.command, .control, .option, .shift]),
                    pins.indices.contains(current)
                else { return .ignored }
                pointer = nil
                switch key.key {
                case .leftArrow: cursor = max(0, current - 1)
                case .rightArrow: cursor = min(pins.count - 1, current + 1)
                case .return, .space: activate(pins[current].id)
                default: focus.wrappedValue = .search
                }
                return .handled
            }
        }
    }
}
