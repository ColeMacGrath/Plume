import SwiftUI

/// A paged grid that animates only one saved picture to and from the live page's bounds.
struct TabGrid: View {
    /// The window owning all cards.
    let tabs: TabsModel
    /// The open-tab order, refreshed when the tab list or its split layout changes.
    let items: [Tab]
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
                ForEach(visible) { tab in
                    let index = visible.firstIndex(where: { $0.id == tab.id }) ?? start
                    let moving = index == anchor
                    let frame = layout.frame(at: index, anchor: anchor, progress: travel)
                    let fraction = moving ? travel : 1
                    TabPicture(tabs: tabs, tab: tab) { image in
                        OverviewCard(
                            tab: tab, index: index, picture: image,
                            badge: tabs.isPrivate ? nil : tabs.decoration(for: tab.id),
                            highlighted: cursor == index, progress: fraction
                        ) {
                            if ready { overview.choose(tab.id) }
                        }
                        .opacity(moving && image != nil && !still ? 1 : travel)
                    }
                    .frame(width: frame.width, height: frame.height)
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
                if overview.expanding, items.indices.contains(cursor) { overview.choose(items[cursor].id) }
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
                            overview.choose(items[cursor].id)
                        }
                    }
            )
        }
        .onAppear {
            cursor = items.firstIndex { $0.id == tabs.session.selection } ?? 0
            anchor = cursor
            if overview.tracking == nil { focused = true }
        }
        .onChange(of: overview.tracking, initial: true) {
            if let tracking = overview.tracking { progress = tracking } else { settle() }
        }
        .onChange(of: overview.expanding) {
            if !overview.expanding && overview.tracking == nil { settle() }
        }
    }

    private func move(_ delta: Int, count: Int) {
        guard overview.expanding, overview.tracking == nil else { return }
        cursor = min(max(0, count - 1), max(0, cursor + delta))
    }

    private func settle() {
        let opening = overview.expanding
        let destination = overview.destination
        ready = false
        if !opening {
            anchor = items.firstIndex { $0.id == (destination ?? tabs.session.selection) } ?? 0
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
