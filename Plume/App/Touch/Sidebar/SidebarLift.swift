import SwiftUI

/// Lets a finger take a tab out of the sidebar, right away or after holding it.
///
/// A quick pull toward the page follows ``SidebarCarry``. Holding opens the menu, and a finger that moves on from there
/// carries the tab in any direction, the way every app on iPad lifts things. A pointer lifts it at once.
struct SidebarLift: ViewModifier {
    /// The tab under the finger.
    let tab: TouchTab
    /// The window.
    let stage: Stage
    /// Whether the row is on its way, for a tab that has one.
    var dragging: Binding<Bool>?

    func body(content: Content) -> some View {
        content
            .contentShape(.dragPreview, .rect(cornerRadius: Theme.tileRadius))
            .draggable(CarriedCard(id: tab.id))
            .dragConfiguration(DragConfiguration(allowMove: true))
            .onDragSessionUpdated { session in
                switch session.phase {
                case .initial, .active:
                    if stage.lifted == nil, stage.canLift(tab) {
                        stage.lifted = tab
                        dragging?.wrappedValue = true
                    }
                case .ended:
                    if stage.lifted === tab { stage.sidebarDropped(cancelled: true) }
                    dragging?.wrappedValue = false
                default: break
                }
            }
            .gesture(SidebarCarry(tab: tab, stage: stage, dragging: dragging))
            .onGeometryChange(for: CGFloat.self) {
                $0.frame(in: .named(StageView.space)).midY
            } action: {
                stage.rowHeights[tab.id] = $0
            }
            .onDisappear { stage.rowHeights[tab.id] = nil }
    }
}
