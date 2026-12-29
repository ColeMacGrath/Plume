// plume-allow: only UIPasteboard copies an address and tells whether a site waits, without reading it.
import SwiftUI

/// The address on the clipboard, in both directions.
extension Stage {
    /// Puts the page's address on the clipboard.
    ///
    /// - Parameter tab: The tab.
    func copyAddress(of tab: TouchTab) {
        guard let url = tab.record?.address?.url else { return }
        UIPasteboard.general.url = url
        hasCopiedSite = true
        say(String(localized: "Copied"))
    }

    /// Finds out whether a website was copied, without reading it.
    ///
    /// Runs when a finger comes down on the address, so nothing watches the clipboard in the meantime. The answer only
    /// decides whether the strip offers a visit.
    func checkClipboard() {
        guard clipboardCheck == nil else { return }
        clipboardCheck = Task {
            let found = await Self.mayHoldSite()
            clipboardCheck = nil
            guard found != hasCopiedSite else { return }
            hasCopiedSite = found
            refreshStrip()
        }
    }

    /// Shows or hides the visit in an open strip, unless a finger is on one of its items.
    func refreshStrip() {
        guard let strip, strip.control == .main, isStripOpen || touch?.mode == .menu, hover == nil else { return }
        let items = items(for: .main)
        guard items != strip.items else { return }
        animate(Feel.drop) { self.strip?.items = items }
    }

    /// Opens the copied website in the tab on screen.
    ///
    /// This is the only moment Plume reads the clipboard. iOS may ask the person first. The text gets the same checks
    /// as a typed address and never becomes a search, so a copied password can't reach a search engine.
    func visitCopiedSite() {
        let tab = browser.tab
        Task {
            guard let text = try? await Self.copiedSite() else {
                return say(String(localized: "Pasting isn’t allowed"))
            }
            guard let address = AddressInput.destination(text, search: { _ in nil }) else {
                return say(String(localized: "No website copied"))
            }
            // The question of iOS can wait for long. Another tab never gets the page.
            guard browser.tab === tab else { return }
            go(to: address)
        }
    }

    /// Asks only for the kind of content, which iOS allows without a question.
    @concurrent nonisolated private static func mayHoldSite() async -> Bool {
        let found = try? await UIPasteboard.general.detectedPatterns(for: [\.probableWebURL])
        return found?.contains(\.probableWebURL) == true
    }

    /// Reads the address away from the main actor, because the question of iOS holds the call until its answer.
    ///
    /// Throws when the person, or a setting of iOS, says no.
    @concurrent nonisolated private static func copiedSite() async throws -> String {
        try await UIPasteboard.general.detectedValues(for: [\.probableWebURL]).probableWebURL
    }
}
