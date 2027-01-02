import SwiftUI

/// The sidebar of the Mac over this window: every page still opens in a circle beside its row.
extension Stage: TabHost {
    var tabs: TabsModel { browser.tabs }
    var stacksPanes: Bool { panes().isStacked }
    var canCloseAll: Bool { browser.list.count > 1 }

    /// The edge of the page beside a row.
    ///
    /// - Parameter id: A tab of the space on screen.
    /// - Returns: A point in the window, where a circle opens.
    private func beside(_ id: UUID) -> CGPoint {
        CGPoint(x: pageArea.minX, y: rowHeights[id] ?? pageArea.midY)
    }

    func openRow(_ id: UUID) {
        let tab = browser.handle(id)
        if tab.record?.state == .closed { openPin(id, from: beside(id)) } else { show(tab, from: beside(id)) }
    }

    func closeRow(_ id: UUID) { closeTab(browser.handle(id), from: beside(id)) }

    func askToCloseAll() { isClosingAll = true }

    func canPlaceBeside(_ tab: Tab) -> Bool {
        let tab = browser.handle(tab.id)
        return tab !== browser.tab && browser.pair?.contains(tab) != true && browser.canJoin(tab)
            && browser.canShare(browser.tab)
    }

    func placeBeside(_ id: UUID) { split(with: browser.handle(id)) }

    func part(_ id: UUID) {
        let tab = browser.handle(id)
        if browser.pair?.contains(tab) == true { leaveSplit() } else { animate(Feel.page) { browser.ungroup(tab) } }
    }

    func exchangeSides(_ id: UUID) { animate(Feel.page) { tabs.swapSides(of: id) } }

    func togglePinned(_ id: UUID) {
        let tab = browser.handle(id)
        guard tab.isPinned else { return togglePin(tab) }
        animate(Feel.page) { tabs.togglePin(id) }
        say(String(localized: "Unpinned"))
    }

    func editPin(_ pin: Tab) { open(.pin(pin.id)) }

    func carryRow(_ row: CarriedRow, dragging: Binding<Bool>, leave: @escaping () -> Void) -> SidebarLift {
        SidebarLift(tab: browser.handle(row.tab.id), stage: self, dragging: dragging)
    }

    // MARK: Carry a row

    /// Whether a tab can move at all: to another place in the list, or to one half of the page.
    ///
    /// - Parameter tab: A tab of the space on screen.
    /// - Returns: False while a card is open.
    func canLift(_ tab: TouchTab) -> Bool {
        tab.record != nil && card == nil && !isGridShown && (tabs.leftSide(of: tab.id) == nil || canLand(tab))
    }

    private func canLand(_ tab: TouchTab) -> Bool { browser.canJoin(tab) && browser.canShare(browser.tab) }

    /// Follows a tab that a finger or the pointer takes out of its row.
    ///
    /// - Parameters:
    ///   - tab: A pinned site, open or not, or any other tab.
    ///   - point: Where the finger is.
    func sidebarCarried(_ tab: TouchTab, to point: CGPoint) {
        guard let record = tab.record else { return }
        if carry == nil {
            guard canLift(tab) else { return }
            finishReveal()
            thuds += 1
            carry = Carry(tab: tab, point: point)
            tabs.lifted = LiftedTab(id: tab.id, caption: tab.title, site: tab.host, point: point)
        }
        guard carry?.tab === tab else { return }
        tabs.dragRow(record, at: point)
        moveCarry(to: point, over: pageArea.contains(point) && canLand(tab) ? side(at: point) : nil)
    }

    /// The finger let go of a tab from the sidebar.
    ///
    /// - Parameter cancelled: Whether the system took the touch.
    func sidebarDropped(cancelled: Bool) {
        lifted = nil
        guard let carry, let point = carry.point else { return }
        let id = carry.tab.id
        guard !cancelled, carry.side == nil, let drop = tabs.rowDrop else {
            tabs.endRowDrag(id)
            return cancelled ? animate(Feel.drop) { self.carry = nil } : endCarry()
        }
        self.carry = nil
        thuds += 1
        if drop.zone == .join {
            // Both pages open together beside the row.
            change(from: CGPoint(x: pageArea.minX, y: point.y)) {
                browser.share = 0.5
                _ = tabs.dropRow(id, at: point)
            }
        } else {
            animate(Feel.drop) { _ = tabs.dropRow(id, at: point) }
        }
    }

    /// The tab left the window on its way.
    func sidebarLeft() {
        if let carry { tabs.endRowDrag(carry.tab.id) }
        animate(Feel.drop) { carry = nil }
    }
}
