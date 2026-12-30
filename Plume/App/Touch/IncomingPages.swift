import SwiftUI

/// Opens links from other apps once the tabs are back, each in the space it belongs to.
struct IncomingPages: ViewModifier {
    /// The window, absent until the storage is open.
    let stage: Stage?
    /// The checked links that this window received.
    @Bindable var links: IncomingLinks
    /// Whether the window shows its last space again.
    let isRestored: Bool
    /// The space of a link that would end a call, while the person decides.
    @State private var asking: TouchSpace?
    /// Whether the person agreed to end the call for the next link.
    @State private var endsCall = false

    /// Each change looks at the waiting links again.
    private struct Trigger: Equatable {
        let space: UUID
        let arrivals: Int
    }

    private var trigger: Trigger? {
        guard isRestored, let stage, !stage.holdsLinks, asking == nil, !links.pending.isEmpty else { return nil }
        return Trigger(space: stage.browser.space.id, arrivals: links.arrivals)
    }

    /// The explanation waits until nothing covers the window.
    private var explains: Binding<Bool> {
        Binding {
            links.rejected && asking == nil
                && stage.map { $0.sheet == nil && $0.game == nil && !$0.isClosingAll } == true
        } set: {
            if !$0 { links.rejected = false }
        }
    }

    private var asks: Binding<Bool> {
        Binding(get: { asking != nil }, set: { if !$0 { asking = nil } })
    }

    func body(content: Content) -> some View {
        content
            .task(id: trigger) {
                guard trigger != nil, let stage else { return }
                // One pass opens them all. SwiftUI drops a trigger that changes too often within one frame.
                while !Task.isCancelled, let next = links.pending.first {
                    switch await stage.place(next, endingCalls: endsCall) {
                    case .here: stage.open(links.pending.removeFirst(), from: links)
                    case .later: return
                    case .call(let space): return asking = space
                    case .refused:
                        links.pending.removeFirst()
                        links.rejected = true
                    }
                    endsCall = false
                }
            }
            .alert("Open this link in \(asking?.name ?? "")?", isPresented: asks, presenting: asking) { _ in
                Button("End call and open", role: .destructive) { endsCall = true }
                Button("Don’t open", role: .cancel) { if !links.pending.isEmpty { links.pending.removeFirst() } }
            } message: { _ in
                Text("A link rule opens it in that space. Your call ends when this window changes spaces.")
            }
            .alert("Couldn’t open an incoming link.", isPresented: explains) { Button("OK", role: .cancel) {} }
    }
}

/// What can happen to the next link from another app.
enum LinkPlace: Equatable {
    /// Its space is on screen.
    case here
    /// The window is on its way there, or waits for something else first.
    case later
    /// Its space is another one, and going there would end a call.
    case call(TouchSpace)
    /// Its rules can’t be read, or its space is gone.
    case refused
}

extension Stage {
    /// Whether links from other apps have to wait.
    ///
    /// A question belongs to the tabs under it, so nothing may replace those before the answer.
    var holdsLinks: Bool { !acceptsHomeAction || browser.root.directory.busy }

    /// Brings the space of a link to the screen, or says why it can’t open.
    ///
    /// A link never opens in a space that its rule doesn’t name. Those have other sign-ins and another history.
    ///
    /// - Parameters:
    ///   - destination: The next link.
    ///   - endingCalls: Whether the person agreed to end this window’s calls for it.
    /// - Returns: What to do with the link.
    func place(_ destination: IncomingLinks.Destination, endingCalls: Bool = false) async -> LinkPlace {
        let directory = browser.root.directory
        var named: UUID?
        if case .web(let address) = destination {
            let rules = browser.root.linkRules
            await rules.load()
            guard !Task.isCancelled, !holdsLinks else { return .later }
            guard rules.ready, !rules.busy else { return .refused }
            // A rule that names a browser of a Mac has no meaning here.
            if case .space(let id) = rules.match(address) {
                guard directory.loaded, directory.listings.contains(where: { $0.id == id }) else { return .refused }
                named = id
            }
        }
        // Another app never opens anything in private browsing.
        let target = named ?? browser.ordinarySpace.id
        guard target != browser.space.id else { return .here }
        if !endingCalls, !browser.tabs.calls.isEmpty, let space = browser.spaces.first(where: { $0.id == target }) {
            return .call(space)
        }
        browser.leavePrivate()
        browser.select(target)
        return browser.space.id == target ? .later : .refused
    }

    /// Opens a link whose space is on screen.
    ///
    /// - Parameters:
    ///   - destination: The link, already taken from the queue.
    ///   - links: The rest of the queue, which also reports a link that didn’t open.
    func open(_ destination: IncomingLinks.Destination, from links: IncomingLinks) {
        // Settings or a list would hide the page that the person just asked for.
        sheet = nil
        game = nil
        let tabs = browser.tabs, middle = CGPoint(x: window.size.width / 2, y: window.size.height / 2)
        switch destination {
        case .web(let address):
            if !links.pending.isEmpty {
                // Only the last of several links is shown. The others are saved and load once they’re opened.
                if tabs.openTab(address, selecting: false) == nil { links.rejected = true }
            } else if browser.tab.isBlank {
                go(to: address)
            } else {
                newTab(address, from: middle)
            }
        case .file(let file):
            if !tabs.openFile(
                file, proxy: browser.sessions.space.proxyBridge, open: ExternalLinks.follow(in: tabs, links))
            {
                links.rejected = true
            }
        }
    }
}
