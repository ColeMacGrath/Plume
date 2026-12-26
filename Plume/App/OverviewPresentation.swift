import SwiftUI

/// Connects the active document's gestures to its own window and protects native prompts.
struct OverviewPresentation: ViewModifier {
    /// The current space's tab list.
    let tabs: TabsModel
    /// The shared state for menu, pointer and keyboard commands.
    let overview: TabOverview
    /// Whether another native interaction has priority.
    let blocked: Bool
    /// Whether to skip motion.
    let still: Bool

    func body(content: Content) -> some View {
        let page = tabs.current?.navigation
        let items = tabs.overviewTabs
        let enabled = !blocked && tabs.ready && !items.isEmpty
        let visible = enabled && overview.token != nil
        let tracking = overview.isTracking
        content
            .allowsHitTesting(!visible)
            .accessibilityHidden(true, isEnabled: visible)
            .overlay {
                if enabled, let token = overview.token {
                    TabGrid(
                        tabs: tabs, items: OverviewSlot.slots(items, in: tabs), overview: overview, token: token,
                        still: still
                    )
                    .id(token)
                    .allowsHitTesting(!tracking)
                    .accessibilityHidden(tracking)
                }
            }
            .onChange(of: enabled ? page.map(ObjectIdentifier.init) : nil, initial: true) {
                [weak tabs, weak overview] in
                if let page, enabled {
                    var feedback = AlignmentFeedback()
                    page.onOverview = { [weak page, weak tabs, weak overview] value, ended in
                        guard let page, tabs?.current?.navigation === page else { return }
                        guard let overview, overview.token == nil || overview.tracking != nil else { return }
                        if overview.token == nil { feedback = AlignmentFeedback() }
                        if feedback.crossing(value, ended: ended) { AlignmentFeedback.pinch() }
                        overview.pinch(value, ended: ended)
                    }
                } else {
                    page?.onOverview = nil
                }
            }
            .onChange(of: enabled) { if !enabled { overview.reset() } }
            .onChange(of: tabs.session.selection) {
                guard let destination = overview.destination, destination == tabs.session.selection else {
                    overview.reset()
                    return
                }
            }
            // Joining or separating two tabs only changes their order, and the cards stay.
            .onChange(of: Set(items.map(\.id))) { overview.reset() }
            .onDisappear {
                page?.onOverview = nil
                overview.reset()
            }
    }
}
