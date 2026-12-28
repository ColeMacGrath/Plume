import SwiftUI

/// Lets a finger take a tab out of the sidebar, right away or after holding it.
///
/// A quick pull toward the page follows ``SidebarCarry``. Holding opens the menu, and a finger that moves on from there
/// carries the tab in any direction, the way every app on iPad lifts things.
struct SidebarLift: ViewModifier {
    /// The tab under the finger.
    let tab: TouchTab
    /// The window.
    let stage: Stage

    func body(content: Content) -> some View {
        content
            .contentShape(.dragPreview, .rect(cornerRadius: Theme.tileRadius))
            .draggable(CarriedCard(id: tab.id))
            .dragConfiguration(DragConfiguration(allowMove: true))
            .onDragSessionUpdated { session in
                switch session.phase {
                case .initial, .active:
                    if stage.lifted == nil, stage.browser.canJoin(tab) { stage.lifted = tab }
                case .ended: if stage.lifted === tab { stage.sidebarDropped(cancelled: true) }
                default: break
                }
            }
            .gesture(SidebarCarry(tab: tab, stage: stage))
    }
}
