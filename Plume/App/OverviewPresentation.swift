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
        let enabled = !blocked && tabs.ready && !tabs.session.tabs.isEmpty
        let visible = enabled && overview.token != nil
        content
            .allowsHitTesting(!visible)
            .accessibilityHidden(true, isEnabled: visible)
            .overlay {
                if enabled, let token = overview.token {
                    TabGrid(tabs: tabs, overview: overview, token: token, still: still)
                        .id(token)
                }
            }
            .onChange(of: enabled ? page.map(ObjectIdentifier.init) : nil, initial: true) {
                [weak tabs, weak overview] in
                if let page, enabled {
                    var feedback = AlignmentFeedback()
                    page.onOverview = { [weak page, weak tabs, weak overview] value, ended in
                        guard let page, tabs?.current?.navigation === page else { return }
                        let interactive = overview?.token == nil || overview?.tracking != nil
                        overview?.pinch(value, ended: ended)
                        if interactive && feedback.crossing(value, ended: ended) { AlignmentFeedback.pinch() }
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
            .onChange(of: tabs.session.tabs.count) { overview.reset() }
            .onDisappear {
                page?.onOverview = nil
                overview.reset()
            }
    }
}
