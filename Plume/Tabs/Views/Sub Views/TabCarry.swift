import SwiftUI

/// Moves a row with the pointer: to another place in the list, onto another tab or over the page.
struct TabCarry: ViewModifier {
    /// The list that receives the row.
    let model: TabsModel
    /// The row.
    let row: CarriedRow
    /// Whether the row is on its way.
    @Binding var dragging: Bool
    /// Gives the keyboard back to the page.
    let leave: () -> Void
    @GestureState private var held = false

    func body(content: Content) -> some View {
        let tab = row.tab
        content
            .simultaneousGesture(
                DragGesture(minimumDistance: Theme.gap, coordinateSpace: .global)
                    .updating($held) { _, state, _ in state = true }
                    .onChanged { sample in
                        guard row.movable else { return }
                        model.lifted = LiftedTab(
                            id: tab.id, caption: row.caption, site: tab.address?.authority, point: sample.location)
                        model.dragRow(tab, at: sample.location)
                    }
                    .onEnded { sample in
                        if model.dropRow(tab.id, at: sample.location) { AlignmentFeedback.tap() }
                        leave()
                    }
            )
            // Also true when the system cancels the drag.
            .onChange(of: held) {
                dragging = held
                if !held { model.endRowDrag(tab.id) }
            }
            .onDisappear { model.endRowDrag(tab.id) }
    }
}

/// A Mac window changes its tabs at once, without a transition of its own.
extension TabsModel: TabHost {
    var tabs: TabsModel { self }
    var stacksPanes: Bool { false }
    var canCloseAll: Bool { false }

    func openRow(_ id: UUID) { choose(id) }
    func closeRow(_ id: UUID) { close(id) }
    func askToCloseAll() {}
    func canPlaceBeside(_ tab: Tab) -> Bool {
        leftSide(of: tab.id) == nil && !tab.transient && session.selection.map { $0 != tab.id } == true
            && current != nil && pair == nil
    }
    func placeBeside(_ id: UUID) { split(with: id) }
    func part(_ id: UUID) { ungroup(id) }
    func exchangeSides(_ id: UUID) { swapSides(of: id) }
    func togglePinned(_ id: UUID) { togglePin(id) }
    func editPin(_ pin: Tab) { editingPin = pin }
    func carryRow(_ row: CarriedRow, dragging: Binding<Bool>, leave: @escaping () -> Void) -> TabCarry {
        TabCarry(model: self, row: row, dragging: dragging, leave: leave)
    }
}
