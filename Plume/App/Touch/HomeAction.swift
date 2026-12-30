import SwiftUI

/// The fixed menu on the app icon, identical for ordinary and private browsing.
enum HomeAction: String, CaseIterable {
    /// A new private start page in this window.
    case privateTab = "plume.privateTab"
    /// A start page in the last ordinary space.
    case newTab = "plume.newTab"
    /// Bookmarks of the last ordinary space.
    case bookmarks = "plume.bookmarks"
    /// Transfers of the last ordinary space.
    case downloads = "plume.downloads"
}

extension Stage {
    /// Whether nothing waits for an answer that a Home Screen choice would answer or replace.
    var acceptsHomeAction: Bool {
        browser.tabs.ready && card != .question && !isAsking(browser.tab) && !isClosingAll
    }

    /// Runs one explicit Home Screen choice without answering or replacing a pending question.
    /// - Parameter action: The command received by this window.
    func perform(_ action: HomeAction) {
        guard acceptsHomeAction else { return }
        fingerLost()
        finishReveal()
        finishSlide()
        leaveTouchStates()
        card = nil
        sheet = nil
        game = nil
        toast = nil
        let point = frame(.main).center
        if action != .privateTab, browser.space.isPrivate {
            browser.leavePrivate()
            guard !browser.space.isPrivate else { return }
        }
        switch action {
        case .privateTab: newPrivateTab(from: point)
        case .newTab: newTab(from: point)
        case .bookmarks: sheet = .bookmarks
        case .downloads: sheet = .downloads
        }
    }
}
