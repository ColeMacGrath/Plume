import SwiftUI

/// A paged grid that animates only one saved picture to and from the live page's bounds.
struct TabGrid: View {
    /// The window owning all cards.
    let tabs: TabsModel
    /// The cards in open-tab order, refreshed when the tab list or its split layout changes.
    let items: [OverviewSlot]
    /// The native pinch and keyboard state.
    let overview: TabOverview
    /// The unique presentation that can complete this animation.
    let token: UUID
    /// Whether to switch without a moving picture.
    let still: Bool
    @State private var progress: CGFloat = 0
    @State private var cursor = 0
    @State private var anchor = 0
    @State private var ready = false
    @State private var drop: UUID?
    /// Stays set until the click that ends a drag is over, so that click doesn’t open the card.
    @State private var carried = false
    @GestureState private var carrying = false
    @GestureState private var spread = AlignmentFeedback()
    @FocusState private var focused: Bool
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        GeometryReader { geometry in
            let layout = OverviewLayout(size: geometry.size)
            let count = items.count
            let start = (min(max(0, count - 1), cursor) / layout.capacity) * layout.capacity
            let visible = items[start..<min(count, start + layout.capacity)]
            let travel = still ? (overview.expanding ? 1.0 : 0.0) : progress
            ZStack(alignment: .topLeading) {
                theme.surface.opacity(travel)
                HStack(spacing: Theme.inset) {
                    Label("All tabs", systemImage: "square.grid.2x2").font(Theme.title)
                    Spacer()
                    Button("Previous cards", systemImage: "chevron.left") {
                        move(-layout.capacity, count: count)
                    }
                    .labelStyle(.iconOnly).disabled(start == 0)
                    Text("\(start / layout.capacity + 1) of \((count + layout.capacity - 1) / layout.capacity)")
                        .font(.callout)
                    Button("Next cards", systemImage: "chevron.right") {
                        move(layout.capacity, count: count)
                    }
                    .labelStyle(.iconOnly).disabled(start + layout.capacity >= count)
                    Button("Done") { overview.choose(nil) }.keyboardShortcut(.cancelAction)
                }
                .buttonStyle(.glass)
                .padding(.horizontal, Theme.margin)
                .padding(.leading, Theme.trafficLights)
                .frame(height: Theme.header)
                .opacity(travel)
                ForEach(visible) { slot in
                    let index = visible.firstIndex(where: { $0.id == slot.id }) ?? start
                    let moving = index == anchor
                    let frame = layout.frame(at: index, anchor: anchor, progress: travel)
                    let card = OverviewSlotCard(
                        tabs: tabs, slot: slot, index: index, highlighted: cursor == index, targeted: drop == slot.id,
                        progress: moving ? travel : 1, fade: moving && !still ? 1 : travel, choose: choose,
                        separate: { tabs.ungroup(slot.id) }, join: { join(slot.id, to: tabs.session.selection) })
                    card
                        .frame(width: frame.width, height: frame.height)
                        .opacity(carrying && tabs.lifted?.id == slot.id ? 0.4 : 1)
                        .simultaneousGesture(lift(slot, over: visible, in: geometry, layout))
                        .position(x: frame.midX, y: frame.midY)
                        .zIndex(moving ? 1 : 0)
                }
            }
            .contentShape(Rectangle())
            .clipped()
            .foregroundStyle(theme.ink)
            .focusable()
            .focusEffectDisabled()
            .focused($focused)
            .onMoveCommand { direction in
                switch direction {
                case .left: move(-1, count: count)
                case .right: move(1, count: count)
                case .up: move(-layout.columns, count: count)
                case .down: move(layout.columns, count: count)
                default: break
                }
            }
            .onKeyPress(.return) {
                if overview.expanding, items.indices.contains(cursor) { overview.choose(tab(of: items[cursor])) }
                return .handled
            }
            .onExitCommand { overview.choose(nil) }
            .simultaneousGesture(
                MagnifyGesture()
                    .updating($spread) { value, feedback, _ in
                        // AppKit can suppress feedback after contact ends.
                        if ready, items.indices.contains(cursor), feedback.spreading(value.magnification) {
                            AlignmentFeedback.pinch()
                        }
                    }
                    .onEnded { value in
                        if ready, items.indices.contains(cursor), AlignmentFeedback.opensCard(value.magnification) {
                            overview.choose(tab(of: items[cursor]))
                        }
                    }
            )
        }
        .onAppear {
            cursor = items.firstIndex { $0.contains(tabs.session.selection) } ?? 0
            anchor = cursor
            if overview.tracking == nil { focused = true }
        }
        .onChange(of: overview.tracking, initial: true) {
            if let tracking = overview.tracking { progress = tracking } else { settle() }
        }
        .onChange(of: carrying) {
            guard !carrying else { return }
            drop = nil
            tabs.lifted = nil
            Task { carried = false }
        }
        .onChange(of: overview.expanding) {
            if !overview.expanding && overview.tracking == nil { settle() }
        }
    }

    private func move(_ delta: Int, count: Int) {
        guard overview.expanding, overview.tracking == nil else { return }
        cursor = min(max(0, count - 1), max(0, cursor + delta))
    }

    private func choose(_ id: UUID) {
        if ready, !carried { overview.choose(id) }
    }

    /// The tab that a card opens: the one in use, or the first page of another split.
    private func tab(of slot: OverviewSlot) -> UUID {
        slot.contains(tabs.session.selection) ? tabs.session.selection ?? slot.id : slot.id
    }

    /// Carries a card onto another one, which opens both side by side.
    ///
    /// The drag stays inside the window and never exports a site or address.
    private func lift(
        _ slot: OverviewSlot, over visible: ArraySlice<OverviewSlot>, in geometry: GeometryProxy,
        _ layout: OverviewLayout
    ) -> some Gesture {
        DragGesture(minimumDistance: Theme.gap, coordinateSpace: .global)
            .updating($carrying) { _, state, _ in state = true }
            .onChanged { sample in
                guard ready, overview.expanding, tabs.canPair(slot.id) else { return }
                carried = true
                tabs.lifted = LiftedTab(
                    id: slot.id, caption: tabs.caption(for: slot.first), site: slot.first.address?.authority,
                    point: sample.location)
                let origin = geometry.frame(in: .global).origin
                let point = CGPoint(x: sample.location.x - origin.x, y: sample.location.y - origin.y)
                let index = visible.indices.first { layout.frame(at: $0).contains(point) }
                let target = index.map { visible[$0].id }.flatMap { tabs.canPair(slot.id, with: $0) ? $0 : nil }
                if target != drop { drop = target }
            }
            .onEnded { _ in
                if let drop { join(slot.id, to: drop) }
            }
    }

    /// Opens two tabs side by side and grows their shared card.
    private func join(_ id: UUID, to target: UUID?) {
        guard ready, let target, tabs.canPair(id, with: target), tabs.join(id, to: target) else { return }
        AlignmentFeedback.tap()
        overview.choose(id)
    }

    private func settle() {
        let opening = overview.expanding
        let destination = overview.destination
        ready = false
        if !opening {
            anchor = items.firstIndex { $0.contains(destination ?? tabs.session.selection) } ?? 0
            cursor = anchor
            // Switch behind the grid before it begins revealing the document.
            if let destination, destination != tabs.session.selection {
                tabs.select(destination)
                guard tabs.session.selection == destination else {
                    overview.reset()
                    return
                }
            }
        }
        // Later card or page animations must not keep the invisible grid intercepting input.
        withAnimation(still ? nil : .smooth(duration: Theme.slide), completionCriteria: .logicallyComplete) {
            progress = opening ? 1 : 0
        } completion: {
            guard overview.token == token, overview.expanding == opening else { return }
            if opening {
                focused = true
                ready = true
            } else {
                overview.reset()
            }
        }
    }
}
