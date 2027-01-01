import SwiftUI

/// A single row of saved sites with keyboard paging and pointer magnification.
///
/// Like the Dock, it lets a pin be dragged to another place, or off the shelf to remove it.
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
    /// Changes the saved order or the pins themselves.
    let actions: ShelfActions

    /// The size and magnification chosen in Settings.
    var tuning = ShelfTuning.compact
    /// Whether the keyboard ring waits for the first key, for a window that people mostly touch.
    var waitsForKeys = false
    /// Goes to the search field.
    let leave: () -> Void

    @Environment(\.plumeTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var pointer: CGFloat?
    @State private var cursor = 0
    @State private var lift: ShelfLift?
    /// Hides the keyboard ring after a drag, until a key is pressed or the focus moves.
    @State private var quiet = false
    /// Counts the places a dragged pin passed, each with one light tap.
    @State private var steps = 0
    @GestureState private var dragging = false
    private static let space = "PinShelf"
    /// Stable name for measuring an icon in the coordinates of its start page.
    static let page = "StartPage"

    /// The parts of a drag that move the other pins.
    private struct Gap: Equatable {
        let pin: UUID?
        let slot: Int?
    }

    var body: some View {
        GeometryReader { proxy in
            let space = Self.page
            let width = proxy.size.width
            let capacity = ShelfLayout.capacity(width: width, count: pins.count, tuning: tuning)
            let current = min(cursor, max(0, pins.count - 1))
            let first = current / capacity * capacity
            let end = min(first + capacity, pins.count)
            let group = pins[first..<end]
            // A drag counts only while its page is the one on screen.
            let lift = lift.flatMap { $0.fits(group.map(\.id)) ? $0 : nil }
            let keyboard = focus.wrappedValue == .shelf && !quiet
            let anchor = ShelfLayout.center(of: current - first, count: group.count, width: width, tuning: tuning)
            let x = pointer ?? anchor
            let highlighted = lift == nil && (pointer != nil || keyboard)
            let layout = ShelfLayout(
                count: lift?.removing == true ? group.count - 1 : group.count, pointer: x,
                growth: !still && highlighted ? 1 : 0, width: width, tuning: tuning)
            let gap = Gap(pin: lift?.id, slot: lift?.slot)
            let center = Theme.shelfArea - tuning.plateHeight / 2
            let activate: (UUID) -> Void = { id in
                guard lift == nil, let index = group.firstIndex(where: { $0.id == id }) else { return }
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
                    .opacity(layout.icons.isEmpty ? 0 : 1)
                    .animation(still ? nil : .spring(duration: Theme.snap, bounce: 0.15), value: gap)
                ForEach(group) { pin in
                    if let index = group.firstIndex(where: { $0.id == pin.id }) {
                        let held = lift?.id == pin.id ? lift : nil
                        let icon = held == nil ? layout.icons[lift?.place(of: index - first) ?? index - first] : nil
                        let spot = held?.center ?? CGPoint(x: icon?.center ?? 0, y: center)
                        PinTile(
                            pin: pin, side: icon?.side ?? tuning.largest, hitMargin: tuning.gap / 2,
                            focused: keyboard && index == current && lift == nil, select: activate, tuning: tuning
                        )
                        .shadow(color: held == nil ? .clear : theme.shadow, radius: Theme.space, y: Theme.compact)
                        .contextMenu { menu(for: pin, at: spot, in: proxy) }
                        .accessibilityActions {
                            if index > 0 { Button("Move earlier") { step(index, by: -1) } }
                            if index + 1 < pins.count { Button("Move later") { step(index, by: 1) } }
                        }
                        .accessibilityIdentifier("shelf-\(index + 1)")
                        .highPriorityGesture(drag(pin, at: index - first, from: spot, in: group, of: proxy))
                        .position(spot)
                        // The held pin stays under the pointer while the others make room.
                        .animation(
                            still || held != nil ? nil : .spring(duration: Theme.snap, bounce: 0.15), value: gap
                        )
                        .zIndex(held == nil ? 0 : 1)
                    }
                }
                if let lift, lift.removing {
                    let above = lift.center.y - tuning.largest / 2 - Theme.margin
                    let top = proxy.bounds(of: .named(space))?.minY ?? 0
                    Text("Remove")
                        .font(Theme.date)
                        .padding(.horizontal, Theme.inset)
                        .padding(.vertical, Theme.compact)
                        .background(opaque ? theme.surface : .clear, in: .capsule)
                        .glassEffect(opaque ? .identity : .regular.tint(theme.tint), in: .capsule)
                        .position(
                            x: lift.center.x,
                            y: above - Theme.margin > top ? above : lift.center.y + tuning.largest / 2 + Theme.margin
                        )
                        .zIndex(1)
                        .transition(OpacityTransition().combined(with: ScaleTransition(still ? 1 : 0.8)))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                if highlighted, let index = layout.index(at: x) {
                    let pin = group[first + index]
                    let caption = layout.icons[index].caption(in: width, limit: Theme.line)
                    Text(verbatim: pin.name)
                        .font(Theme.date)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(width: caption.width)
                        .position(
                            x: caption.center,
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
            .coordinateSpace(.named(Self.space))
            .animation(still ? nil : .smooth(duration: Theme.fade), value: lift?.removing)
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
            .onGeometryChange(for: CGRect?.self) { [held = self.lift != nil] geometry in
                guard !held, let index = group.firstIndex(where: { $0.id == returning }) else { return nil }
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
            // Pressing a pin focuses the shelf before the drag starts.
            .onChange(of: focus.wrappedValue, initial: true) { if self.lift == nil { quiet = waitsForKeys } }
            // Also puts the pin back when the system cancels the drag.
            .onChange(of: dragging) { if !dragging { self.lift = nil } }
            .sensoryFeedback(.alignment, trigger: steps)
            .task(id: pointer == nil) { if pointer != nil, !still { await PuffView.prepare() } }
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .return, .space, .escape]) { key in
                // Keys can arrive faster than the shelf draws, so this reads the place now, not the one on screen.
                let current = min(cursor, max(0, pins.count - 1))
                guard key.modifiers.isDisjoint(with: [.command, .control, .option, .shift]),
                    pins.indices.contains(current)
                else { return .ignored }
                pointer = nil
                let hidden = quiet && waitsForKeys
                quiet = false
                switch key.key {
                // The first key only shows where the keyboard is.
                case .leftArrow, .rightArrow, .return, .space: if hidden { return .handled }
                default: break
                }
                switch key.key {
                case .leftArrow: cursor = max(0, current - 1)
                case .rightArrow: cursor = min(pins.count - 1, current + 1)
                case .return, .space: activate(pins[current].id)
                default: leave()
                }
                return .handled
            }
        }
    }

    @ViewBuilder private func menu(for pin: ShelfPin, at spot: CGPoint, in proxy: GeometryProxy) -> some View {
        Text(verbatim: pin.site)
        if pin.editable { Button("Edit Pin…", systemImage: "pencil") { actions.edit(pin.id) } }
        Button("Unpin tab") { remove(pin, at: spot, in: proxy) }
    }

    private func drag(
        _ pin: ShelfPin, at index: Int, from spot: CGPoint, in group: ArraySlice<ShelfPin>, of proxy: GeometryProxy
    ) -> some Gesture {
        DragGesture(minimumDistance: Theme.compact, coordinateSpace: .named(Self.space))
            .updating($dragging) { _, state, _ in state = true }
            .onChanged { sample in
                let width = proxy.size.width
                let rest = ShelfLayout(count: group.count, pointer: 0, growth: 0, width: width, tuning: tuning)
                let plate = CGRect(
                    x: rest.plateLeft, y: Theme.shelfArea - tuning.plateHeight, width: rest.plateWidth,
                    height: tuning.plateHeight)
                let page = proxy.bounds(of: .named(Self.page)) ?? plate
                let ids = group.map(\.id)
                // A pin that left the shelf during its drag can’t block the next one.
                let held = lift.flatMap { ids.contains($0.id) ? $0 : nil }
                var next =
                    held
                    ?? ShelfLift(
                        id: pin.id, page: ids, origin: index, center: spot, pointer: sample.startLocation)
                guard next.id == pin.id, next.fits(ids) else { return }
                if next.follow(sample.location, count: group.count, plate: plate, bounds: page, tuning: tuning) {
                    steps += 1
                }
                pointer = nil
                quiet = true
                lift = next
            }
            .onEnded { _ in
                guard let held = lift, held.id == pin.id else { return }
                lift = nil
                // The order changed under the pointer, so letting go changes nothing.
                guard held.fits(group.map(\.id)) else { return }
                if let slot = held.slot {
                    guard slot != held.origin else { return }
                    let others = group.filter { $0.id != pin.id }
                    let after = group.endIndex < pins.count ? pins[group.endIndex].id : nil
                    actions.move(pin.id, others.indices.contains(slot) ? others[slot].id : after)
                } else {
                    remove(pin, at: held.center, in: proxy)
                }
            }
    }

    private func remove(_ pin: ShelfPin, at spot: CGPoint, in proxy: GeometryProxy) {
        let origin = proxy.frame(in: .named(Self.page)).origin
        actions.remove(pin, CGPoint(x: origin.x + spot.x, y: origin.y + spot.y))
    }

    private func step(_ index: Int, by distance: Int) {
        let next = distance < 0 ? index - 1 : index + 2
        actions.move(pins[index].id, pins.indices.contains(next) ? pins[next].id : nil)
        cursor = index + distance
    }
}
