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
        guard SearchProviders.shared.choice == "g" else { return nil }
        #if DEBUG
            return !tabs.isPrivate && space != nil && CommandLine.arguments.contains("-uitest-command")
                ? FakeSuggestions() : nil
        #else
            #if PLUME_STORE
                guard !tabs.isPrivate, let space, let proxy, !proxy.closed else { return nil }
            #else
                guard !tabs.isPrivate, let space, let proxy, proxy.ready, !proxy.lockedOut,
                    proxy.configuration.permits(.suggestions, in: space)
                else { return nil }
            #endif
            return RoutedSuggestions(proxy: proxy, space: space)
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
        var openByAddress: [URL: UUID] = [:]
        var openMatches: [URL: Int] = [:]
        var pinMatches: [URL: Int] = [:]
        guard !phrase.hasPrefix(":") else { return [] }
        let urlPunctuation = CharacterSet(charactersIn: "/?#@:\\")
        let normalized =
            SearchProviders.shared.resolve(phrase)?.search == true
                && phrase.rangeOfCharacter(from: urlPunctuation) == nil ? CommandMatch.normalized(phrase) : ""
        func matchesAddress(_ site: WebAddress) -> Bool {
            site.authority.localizedCaseInsensitiveContains(phrase)
                || site.url.path().localizedCaseInsensitiveContains(phrase)
        }
        func match(_ tab: Tab, site: WebAddress) -> String? {
            let title = tab.pinCaption ?? tabs.decoration(for: tab.id).title ?? site.authority
            return title.localizedCaseInsensitiveContains(phrase) || matchesAddress(site) ? title : nil
        }
        func strength(_ item: CommandMatch) -> Int {
            item.savedStrength(for: normalized)
        }
        for tab in tabs.session.tabs where tab.state != .closed {
            guard let site = tab.address else { continue }
            if openByAddress[site.url] == nil { openByAddress[site.url] = tab.id }
            if items.count >= 4 && (!tab.pinned || tabs.isPrivate) { continue }
            guard let title = match(tab, site: site) else { continue }
            let item = CommandMatch(
                id: tab.id.uuidString, title: title, host: site.authority,
                source: String(localized: "Open tab"), symbol: "macwindow", action: .tab(tab.id),
                origin: tab.pinned && !tabs.isPrivate ? .pin : .other)
            if let index = openMatches[site.url] {
                if strength(item) > strength(items[index]) { items[index] = item }
            } else {
                seen.insert(site.url)
                openMatches[site.url] = items.count
                items.append(item)
            }
        }
        func matchesExistingTab(_ site: WebAddress, title: String, origin: CommandMatch.Origin) -> Bool {
            guard let open = openByAddress[site.url] else { return false }
            let existing = openMatches[site.url]
            let action = existing.map { items[$0].action } ?? .tab(open)
            let id = existing.map { items[$0].id } ?? open.uuidString
            let item = CommandMatch(
                id: id, title: title, host: site.authority,
                source: String(localized: "Open tab"), symbol: "macwindow", action: action, origin: origin)
            if let existing {
                if strength(item) > strength(items[existing]) { items[existing] = item }
            } else {
                seen.insert(site.url)
                openMatches[site.url] = items.count
                items.append(item)
            }
            return true
        }
        var savedPins: [CommandMatch] = []
        if !tabs.isPrivate {
            for tab in tabs.session.tabs where tab.state == .closed && tab.pinned {
                guard let site = tab.savedAddress, let title = match(tab, site: site) else { continue }
                if matchesExistingTab(site, title: title, origin: .pin) { continue }
                let item = CommandMatch(
                    id: tab.id.uuidString, title: title, host: site.authority,
                    source: String(localized: "Reopen pinned tab"), symbol: "pin", action: .tab(tab.id), origin: .pin)
                if let index = pinMatches[site.url] {
                    if strength(item) > strength(savedPins[index]) { savedPins[index] = item }
                } else {
                    seen.insert(site.url)
                    pinMatches[site.url] = savedPins.count
                    savedPins.append(item)
                }
            }
        }
        // More bookmarks than this can match a phrase. One of the others could then match just as well.
        let most = 32
        var isCut = false
        var bookmarks: [CommandMatch] = []
        var history: [CommandMatch] = []
        if !tabs.isPrivate, let space, let library {
            for kind in [LibraryCollection.bookmarks, .history] {
                guard !Task.isCancelled else { return [] }
                let saved = kind == .bookmarks
                guard
                    let rows = try? await library.suggestions(phrase, in: kind, space: space, limit: saved ? most : 8)
                else { continue }
                if saved { isCut = rows.count == most }
                var group: [CommandMatch] = []
                for entry in rows {
                    guard let site = entry.destination else { continue }
                    if saved && matchesExistingTab(site, title: entry.title, origin: .bookmark) { continue }
                    guard seen.insert(site.url).inserted else { continue }
                    group.append(
                        CommandMatch(
                            id: (saved ? "bookmark-" : "history-") + entry.id.uuidString,
                            title: entry.title, host: site.authority,
                            source: saved ? String(localized: "Bookmark") : String(localized: "History"),
                            symbol: saved ? "bookmark" : "clock", action: .visit(site),
                            origin: saved ? .bookmark : .other))
                    if !saved && group.count == 4 { break }
                }
                if saved { bookmarks = group } else { history = group }
            }
        }
        guard !Task.isCancelled else { return [] }
        // A saved name has to be a unique strongest match across all candidates, including hidden rows.
        var best: CommandMatch?
        var highest = 0
        for item in items + savedPins + bookmarks {
            let score = strength(item)
            if score > highest {
                highest = score
                best = item
            } else if score > 0 && score == highest {
                best = nil
            }
        }
        if isCut { best = nil }
        func prioritize(_ group: inout [CommandMatch]) {
            guard let best, let index = group.firstIndex(where: { $0.id == best.id }) else { return }
            var item = group.remove(at: index)
            item.preferred = true
            group.insert(item, at: 0)
        }
        prioritize(&items)
        prioritize(&savedPins)
        prioritize(&bookmarks)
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
