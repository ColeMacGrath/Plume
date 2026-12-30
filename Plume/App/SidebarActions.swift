import SwiftUI

/// Actions belonging to the focused browser window, independent of the key view.
struct SidebarActions {
    /// Whether another presentation owns the window, including permission and quit decisions.
    let suspended: Bool
    /// Whether ordinary tab and page commands must stay unavailable.
    var blocked: Bool { suspended || browser?.navigation.showingScripts == true }

    /// The ready document that may reload, including from its own site controls.
    var reloadTarget: BrowserModel? {
        guard !suspended, let browser, browser.phase == .ready, !browser.navigation.isLoading else { return nil }
        if browser.navigation.showingScripts && browser.navigation.scriptSite == nil { return nil }
        return browser
    }

    /// Whether a sidebar column is reserved.
    let fixed: Bool
    /// The current tab list.
    let tabs: TabsModel
    /// The selected page, if open.
    let browser: BrowserModel?
    /// Adds or removes the reserved column.
    let toggle: () -> Void
    /// Whether the column shows the names of the tabs.
    var full = true
    /// Changes between the full sidebar and its icons.
    var flip: (() -> Void)?
    /// Opens the address field without changing the document width.
    let edit: () -> Void
    /// Opens the list for arrow-key selection.
    let browse: () -> Void
    /// Returns to the source shelf when no history entry precedes the page.
    var returnToShelf: (() -> Void)?
    /// Opens the command bar even with the sidebar hidden.
    var newTab: (() -> Void)?
    /// Whether Command-T can dismiss this window's visible command field.
    var commandPresented = false
    /// Reveals the native start page without closing open documents.
    var showStartPage: (() -> Void)?
    /// Shows a space’s library, optionally starting a bookmark.
    var library: ((LibraryCollection, Bool) -> Void)?
    /// Opens the directory in an ordinary window.
    var spaces: (() -> Void)?
    /// Moves one space in display order.
    var advanceSpace: ((Int) -> Void)?
    /// Toggles the selected window's card grid when no other command has priority.
    var showOverview: (() -> Void)?
    /// Offers the verified playing page a compact window.
    var floatVideo: (() -> Void)?
    /// Opens the current private window's own transfer sheet, even when empty.
    var privateTransfers: (() -> Void)?
}

extension FocusedValues {
    /// The keyboard commands for the active browser window.
    @Entry var sidebarActions: SidebarActions?
}
