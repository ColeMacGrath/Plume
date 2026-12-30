import SwiftUI

extension Stage {
    /// Whether the menu bar can act without interrupting a decision, presentation or gesture.
    var acceptsCommands: Bool {
        browser.tabs.ready && !(browser.space.isPrivate && privateLocked)
            && sheet == nil && game == nil && !isClosingAll && !isAsking(browser.tab)
            && !isStripOpen && pressed == nil && carry == nil && lifted == nil && liftedCard == nil
            && !isPulling && edge == nil && leaving == nil && dividerStart == nil
            && browser.tab.browser?.output == nil
    }

    /// The unobstructed window for page and tab commands.
    var commandTarget: Stage? {
        acceptsCommands && card == nil && !isGridShown ? self : nil
    }

    /// The current document when it is ready for reading commands.
    var readablePage: BrowserModel? {
        guard let page = commandTarget?.browser.tab.browser, page.phase == .ready,
            !page.navigation.isLoading, page.navigation.failure == nil
        else { return nil }
        return page
    }

    /// Closes one tab or, on a final empty Start page, its window.
    /// - Parameter dismiss: The originating window’s dismissal action.
    func closeShortcut(_ dismiss: DismissWindowAction?) {
        guard commandTarget != nil else { return }
        if browser.tabs.closeShortcutTargetsWindow {
            dismiss?()
        } else {
            closeTab(browser.tab, from: commandOrigin)
        }
    }

    /// The origin for page transitions without a tap.
    var commandOrigin: CGPoint { CGPoint(x: pageArea.midX, y: pageArea.midY) }

    /// Selects an adjacent open tab, skipping closed pins and wrapping at the ends.
    /// - Parameter direction: One for next or minus one for previous.
    func cycleTab(_ direction: Int) {
        let tabs = browser.tabs, items = tabs.openTabs
        guard items.count > 1, let index = items.firstIndex(where: { $0.id == tabs.session.selection }) else { return }
        tabs.select(items[(index + direction + items.count) % items.count].id)
    }

    /// Moves through ordinary spaces in their displayed order, wrapping at either end.
    /// - Parameter direction: One for next or minus one for previous.
    func advanceSpace(_ direction: Int) {
        let list = browser.root.directory.listings
        guard !browser.space.isPrivate, list.count > 1,
            let index = list.firstIndex(where: { $0.id == browser.space.id })
        else { return }
        show(TouchSpace(list[(index + direction + list.count) % list.count]), from: commandOrigin)
    }
}
