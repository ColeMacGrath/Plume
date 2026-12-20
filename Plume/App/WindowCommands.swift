import Foundation

/// Connects the active window to its local library, checked tabs and suggestion policy.
struct WindowCommands {
    /// The current window's tabs.
    let tabs: TabsModel
    /// Ordinary storage, absent for a private window.
    let library: (any LibraryStore)?
    /// The ordinary profile, absent when the window cannot use persistent data.
    let space: UUID?
    /// Shared proxy controller enforcing fail-closed routing on suggestion requests.
    var proxy: ProxyController? = nil

    /// Searches loaded top-level documents in this window only.
    ///
    /// - Parameter phrase: The explicit local text query.
    /// - Returns: Tab labels and identities without page text or snippets.
    func inside(_ phrase: String) async -> [CommandMatch] {
        let results = await tabs.containing(phrase)
        guard !Task.isCancelled else { return [] }
        return results.compactMap { tab in
            guard let address = tab.address, let token = tabs.document(tab.id) else { return nil }
            return CommandMatch(
                id: tab.id.uuidString,
                title: tabs.decoration(for: tab.id).title ?? address.authority,
                host: address.authority, source: String(localized: "Page text"),
                symbol: "doc.text.magnifyingglass", action: .inside(tab.id, token, phrase))
        }
    }

    /// The approved provider, or nil when search suggestions are unavailable.
    var service: (any SearchSuggestions)? {
        #if DEBUG
            return !tabs.isPrivate && space != nil && CommandLine.arguments.contains("-uitest-command")
                ? FakeSuggestions() : nil
        #else
            return tabs.isPrivate || space == nil ? nil : GoogleSuggestions(proxyEngine: proxy?.engine, spaceID: space)
        #endif
    }

    /// Finds open tabs, saved pins, bookmarks and completed visits in the receiving window.
    ///
    /// - Parameter phrase: The input to match locally.
    /// - Returns: At most four distinct local destinations in display order.
    func matches(_ phrase: String) async -> [CommandMatch] {
        guard !phrase.isEmpty, phrase.utf8.count <= WebAddress.limit else { return [] }
        var items: [CommandMatch] = []
        var seen = Set<URL>()
        func matchesAddress(_ site: WebAddress) -> Bool {
            site.authority.localizedCaseInsensitiveContains(phrase)
                || site.url.path().localizedCaseInsensitiveContains(phrase)
        }
        func match(_ tab: Tab, site: WebAddress) -> String? {
            let title = tab.pinCaption ?? tabs.decoration(for: tab.id).title ?? site.authority
            return title.localizedCaseInsensitiveContains(phrase) || matchesAddress(site) ? title : nil
        }
        for tab in tabs.session.tabs where tab.state != .closed {
            guard let site = tab.address, let title = match(tab, site: site), seen.insert(site.url).inserted
            else { continue }
            items.append(
                CommandMatch(
                    id: tab.id.uuidString, title: title, host: site.authority,
                    source: String(localized: "Open tab"), symbol: "macwindow", action: .tab(tab.id)))
            if items.count == 4 { break }
        }
        var savedPins: [CommandMatch] = []
        if !tabs.isPrivate {
            for tab in tabs.session.tabs where tab.state == .closed && tab.pinned {
                guard let site = tab.savedAddress, let title = match(tab, site: site), seen.insert(site.url).inserted
                else { continue }
                savedPins.append(
                    CommandMatch(
                        id: tab.id.uuidString, title: title, host: site.authority,
                        source: String(localized: "Reopen pinned tab"), symbol: "pin", action: .tab(tab.id)))
                if savedPins.count == 4 { break }
            }
        }
        var bookmarks: [CommandMatch] = []
        var history: [CommandMatch] = []
        if !tabs.isPrivate, let space, let library {
            for kind in [LibraryCollection.bookmarks, .history] {
                guard !Task.isCancelled else { return [] }
                guard let rows = try? await library.search(phrase, in: kind, space: space, limit: 8) else { continue }
                let saved = kind == .bookmarks
                var group: [CommandMatch] = []
                for entry in rows {
                    guard let site = entry.destination,
                        entry.title.localizedCaseInsensitiveContains(phrase)
                            || entry.folder?.localizedCaseInsensitiveContains(phrase) == true || matchesAddress(site),
                        seen.insert(site.url).inserted
                    else { continue }
                    group.append(
                        CommandMatch(
                            id: (saved ? "bookmark-" : "history-") + entry.id.uuidString,
                            title: entry.title, host: site.authority,
                            source: saved ? String(localized: "Bookmark") : String(localized: "History"),
                            symbol: saved ? "bookmark" : "clock", action: .visit(site)))
                    if group.count == 4 { break }
                }
                if saved { bookmarks = group } else { history = group }
            }
        }
        guard !Task.isCancelled else { return [] }
        // Reserve one row for each matching collection, then fill in source order.
        let beforeHistory = history.isEmpty ? 4 : 3
        let beforeBookmarks = beforeHistory - min(1, bookmarks.count)
        var visible = Array(items.prefix(beforeBookmarks - min(1, savedPins.count)))
        visible += savedPins.prefix(beforeBookmarks - visible.count)
        visible += bookmarks.prefix(beforeHistory - visible.count)
        visible += history.prefix(4 - visible.count)
        return visible
    }
}
