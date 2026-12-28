import SwiftUI

/// Receives a tab that a person carries out of the sidebar.
///
/// It covers the window only during the drag, because a page would otherwise take the drop for itself.
struct LiftTarget: View {
    /// The window.
    let stage: Stage

    var body: some View {
        Color.clear
            .contentShape(.rect)
            .dropDestination(for: CarriedCard.self) { _, session in
                if let tab = stage.lifted { stage.sidebarCarried(tab, to: session.location) }
                stage.sidebarDropped(cancelled: false)
            }
            // The tab moves, so the system shows no plus sign.
            .dropConfiguration { _ in DropConfiguration(operation: .move) }
            .onDropSessionUpdated { session in
                guard let tab = stage.lifted, session.localSession != nil else { return }
                switch session.phase {
                case .entering, .active: stage.sidebarCarried(tab, to: session.location)
                case .exiting: stage.animate(Feel.drop) { stage.carry = nil }
                default: break
                }
            }
            // Nothing stays in the way of the page if the system ends a drag without saying so.
            .onTapGesture { stage.sidebarDropped(cancelled: true) }
            .accessibilityHidden(true)
    }
}
