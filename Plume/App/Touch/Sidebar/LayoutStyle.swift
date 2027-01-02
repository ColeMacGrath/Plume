import SwiftUI

/// How the interface is laid out on iPad.
///
/// A window too narrow for a sidebar always uses the touch style.
nonisolated enum LayoutStyle: String {
    /// The buttons at the bottom, or the sidebar.
    case touch, mac

}

extension Stage {
    /// Plume for Mac uses 248.
    ///
    /// Rows for fingers need a little more.
    static let sidebarWidth: CGFloat = 264

    /// Only a flat window with room for a page beside the sidebar.
    var canUseMac: Bool { window.rail == nil && window.fold == nil && window.size.width >= 744 }
    /// Whether the window uses the Mac style.
    var isMac: Bool { settings.layoutStyle == .mac && canUseMac }

    /// The part of the window with the page.
    var pageArea: CGRect {
        let left = isMac && isSidebarShown ? Self.sidebarWidth : 0
        return CGRect(x: left, y: 0, width: window.size.width - left, height: window.size.height)
    }

    /// The window as the page sees it.
    var pageWindow: BarGeometry {
        var window = window
        window.size = pageArea.size
        window.insets.top = max(window.insets.top, controlsEnd)
        return window
    }

    /// Where the button for a hidden sidebar begins: on the line of the window buttons, or below the clock.
    var sidebarButtonTop: CGFloat {
        windowControls.width > 0 ? max(window.insets.top, 10) : window.insets.top + 8
    }

    /// Where the controls over the top corner of the page end.
    ///
    /// The page begins below them and still scrolls behind, as it does with the clock.
    private var controlsEnd: CGFloat {
        guard isMac else { return windowControls.height }
        // The sidebar has both in its own first row.
        return isSidebarShown ? 0 : sidebarButtonTop + 44 + 6
    }

    /// The middle of the opening circle, measured in the page.
    var revealCenter: CGPoint {
        guard let center = reveal?.center else { return .zero }
        return CGPoint(x: center.x - pageArea.minX, y: center.y - pageArea.minY)
    }

    /// Changes the style of the window.
    func use(_ style: LayoutStyle) {
        finishReveal()
        finishSlide()
        animate(Feel.page) {
            card = nil
            toast = nil
            isSidebarShown = true
            settings.layoutStyle = style
            if isMac { leaveTouchStates() }
        }
    }

    /// The Mac style has no strip, no small address and no cards of all tabs.
    func leaveTouchStates() {
        strip = nil
        isStripOpen = false
        isBarHidden = false
        isGridOpen = false
        isGridShown = false
        isPageParked = false
        place = .full
    }

    /// Where a card stands in the Mac style: search like the command bar, everything else beside the address.
    func macFrame(of card: StageCard) -> DropFrame {
        let area = pageArea
        let top = pageWindow.insets.top + Theme.space
        let bottom = window.size.height - max(keyboard, window.insets.bottom, Theme.outer) - Theme.space
        // FittedCard scrolls a long question inside this space as the keyboard or window moves.
        let height = min(height(of: card), max(1, bottom - top))
        if card == .search {
            let lowest = bottom - height
            // On a start page it grows out of the field.
            if browser.tab.isBlank, let field = startField {
                return DropFrame(
                    field.midX, max(top, min(field.minY, lowest)) + height / 2, field.width, height, corner: 28)
            }
            return DropFrame(
                area.midX, max(top, min(150, lowest)) + height / 2, min(640, area.width - 40), height, corner: 26)
        }
        if case .pin = card {
            // In the middle of the page, and always above the keyboard.
            return DropFrame(
                area.midX, max(top + height / 2, min(area.midY, bottom - height / 2)), min(380, area.width - 24),
                height, corner: 30)
        }
        return DropFrame(area.minX + 12 + 180, top + height / 2, 360, height, corner: 26)
    }
}

extension Stage {
    /// Puts the address on one side of an open iPhone Duo.
    ///
    /// - Parameter side: The side.
    func use(_ side: AddressSide) {
        animate(Feel.page) {
            card = nil
            settings.addressSide = side
        }
    }

    /// Saves the page on screen in the bookmarks of its space.
    ///
    /// - Parameter tab: A tab with a secure website.
    func addBookmark(_ tab: TouchTab) {
        guard !browser.space.isPrivate, let page = tab.page, case .web(let address, true) = page.location,
            let library = LibraryAccess.ordinary(browser.sessions)
        else { return }
        let title = tab.title.isEmpty ? address.authority : tab.title
        let entry = LibraryEntry(address: address.url.absoluteString, title: String(title.prefix(256)))
        Task {
            do {
                try await library.store.append([entry], to: .bookmarks, in: library.space)
                say(String(localized: "Bookmark added"))
            } catch {
                say(String(localized: "Couldn’t save the bookmark"))
            }
        }
    }
}
