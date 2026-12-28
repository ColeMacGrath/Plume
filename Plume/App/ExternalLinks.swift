import SwiftUI

/// Holds only checked links delivered to a single ordinary window, including during recovery.
@Observable final class IncomingLinks {
    /// A system event waiting for its ordinary window.
    enum Destination {
        /// A validated website.
        case web(WebAddress)
        #if os(macOS)
            /// An incoming code request with a matching one-use app return.
            case authorization(WebAddress, ExternalAppCallback)
            /// A sign-in that ends on a port where an app on this Mac listens.
            case loopback(WebAddress, LoopbackReturn)
        #endif
        /// A file whose read scope must be checked before display.
        case file(LocalHTML)
    }
    /// The bounded queue awaiting a ready window.
    var pending: [Destination] = [] {
        didSet { if pending.count > oldValue.count { arrivals += 1 } }
    }
    /// How many destinations ever joined the queue, so a later one is noticed even when the count looks the same.
    private(set) var arrivals = 0
    /// Whether an invalid or excessive incoming request needs an explanation.
    var rejected = false

    /// Accepts only a web destination from Handoff, never a file, callback or restoration payload.
    ///
    /// - Parameter activity: An untrusted activity delivered to this ordinary window.
    func continueBrowsing(_ activity: NSUserActivity) {
        guard activity.activityType == NSUserActivityTypeBrowsingWeb, let url = activity.webpageURL,
            pending.count < 16, let address = ExternalLinks.destination(url)
        else { rejected = true; return }
        pending.append(.web(address))
    }

    /// Validates an incoming link before retaining it in memory.
    ///
    /// - Parameter url: The untrusted URL delivered by the system.
    func receive(_ url: URL) {
        guard pending.count < 16 else { rejected = true; return }
        if let file = LocalHTML(url) {
            pending.append(.file(file))
        } else if let address = ExternalLinks.destination(url) {
            #if os(macOS)
                if let original = WebAddress(url), let callback = ExternalAppCallback(original) {
                    pending.append(.authorization(address, callback))
                    return
                } else if let waiting = LoopbackReturn(url) {
                    pending.append(.loopback(address, waiting))
                    return
                }
            #endif
            pending.append(.web(address))
        } else {
            rejected = true
        }
    }

    #if DEBUG
        /// Opens a small file with a script, as if another app had sent it.
        ///
        /// - Returns: The folder of the file, which the caller removes when its window closes.
        @discardableResult func receiveExample() -> URL? {
            let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            let url = folder.appending(path: "Example.html")
            let page = """
                <!doctype html><meta name=viewport content="width=device-width"><h1>Offline</h1>\
                <button onclick="this.innerText='Ready'">Run example</button>
                """
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
                try page.write(to: url, atomically: true, encoding: .utf8)
                receive(url)
                return folder
            } catch {
                rejected = true
                return nil
            }
        }
    #endif
}

/// Routes checked web links only to an ordinary browser scene.
struct ExternalLinks: ViewModifier {
    /// The destination window.
    let tabs: TabsModel
    /// Whether a decision or transition is pending.
    let blocked: Bool
    /// The explicit rules to apply before opening an incoming link.
    let rules: LinkRulesModel
    /// Optional proxy bridge so opened local HTML files obey global and space kill-switch rules.
    var proxyBridge: WebKitProxyBridge? = nil
    @State private var routing: Task<Void, Never>?
    /// Opens an incoming link in the space named by an explicit rule.
    let join: (WebAddress, UUID, ExternalAppCallback?, LoopbackReturn?) async -> Bool
    @Environment(IncomingLinks.self) private var links: IncomingLinks?
    @Environment(\.plumeTheme) private var theme

    /// Checks the original authority before any upgrade and never turns an invalid link into a search.
    ///
    /// - Parameter url: A link supplied by another app.
    /// - Returns: An absolute HTTPS address, or nil for an ambiguous or unsupported link.
    static func destination(_ url: URL) -> WebAddress? {
        guard url.baseURL == nil, let address = WebAddress(url),
            !address.url.absoluteString.lowercased().contains("%00")
        else { return nil }
        if url.scheme?.lowercased() == "https" { return LinkPrivacy.clean(address) }
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
            parts.port == nil || parts.port == 80
        else { return nil }
        parts.scheme = "https"
        parts.port = nil
        return parts.url.flatMap(WebAddress.init).map(LinkPrivacy.clean)
    }

    /// Opens an unmatched external destination in its receiving ordinary window.
    ///
    /// - Parameters:
    ///   - address: The checked link after upgrades and link cleaning.
    ///   - tabs: The ordinary window that received the system event.
    ///   - authorization: A code transaction from an incoming app link, absent for Handoff and ordinary links.
    ///   - loopback: A sign-in from an incoming app link that ends on a local port.
    ///   - newTab: Opens a separate tab even when the selected tab is an empty start page.
    /// - Returns: False when a new full tab cannot safely be opened.
    static func openTab(
        _ address: WebAddress, in tabs: TabsModel, authorization: ExternalAppCallback? = nil,
        loopback: LoopbackReturn? = nil, newTab: Bool = false
    ) -> Bool {
        guard !tabs.isPrivate, tabs.ready, tabs.usesStartPage, address.url.scheme?.lowercased() == "https",
            tabs.session.tabs.count < 1000
        else { return false }
        if newTab || tabs.current != nil || tabs.selected?.transient == true || tabs.selected?.pinned == true {
            tabs.add()
        }
        return tabs.visitFromStart(address, authorization: authorization, loopback: loopback)
    }

    /// Opens links clicked in a local file as ordinary tabs.
    ///
    /// Such a click happens in Plume. It never starts a sign-in for another app or follows a rule for incoming links,
    /// because the file’s author isn’t an app the person used.
    ///
    /// - Parameters:
    ///   - tabs: The window that shows the file.
    ///   - links: Where a refused link is reported.
    /// - Returns: The action for the file’s tab, which keeps neither object alive.
    static func follow(in tabs: TabsModel, _ links: IncomingLinks) -> (URL) -> Void {
        { [weak tabs, weak links] url in
            guard let tabs, let address = destination(url), openTab(address, in: tabs, newTab: true) else {
                links?.rejected = true
                return
            }
        }
    }

    func body(content: Content) -> some View {
        if !tabs.isPrivate, let links {
            content
                .onChange(of: tabs.ready && !blocked && !links.pending.isEmpty && routing == nil, initial: true) {
                    guard tabs.ready, !blocked, !links.pending.isEmpty, routing == nil else { return }
                    let destination = links.pending.removeFirst()
                    routing = Task {
                        defer { routing = nil }
                        guard !Task.isCancelled else { return }
                        let address: WebAddress
                        #if os(macOS)
                            var authorization: ExternalAppCallback?
                            var loopback: LoopbackReturn?
                        #else
                            let authorization: ExternalAppCallback? = nil
                            let loopback: LoopbackReturn? = nil
                        #endif
                        switch destination {
                        case .file(let file):
                            if !tabs.openFile(file, proxy: proxyBridge, open: Self.follow(in: tabs, links)) {
                                links.rejected = true
                            }
                            return
                        case .web(let site): address = site
                        #if os(macOS)
                            case .authorization(let site, let callback):
                                address = site
                                authorization = callback
                            case .loopback(let site, let waiting):
                                address = site
                                loopback = waiting
                        #endif
                        }
                        await rules.load()
                        guard !Task.isCancelled else { return }
                        guard rules.ready, !rules.busy else { links.rejected = true; return }
                        switch rules.match(address) {
                        case .space(let id):
                            if !(await join(address, id, authorization, loopback)) { links.rejected = true }
                        #if os(macOS)
                            case .browser(let app):
                                if !(await LinkApplications.open(address, in: app)) { links.rejected = true }
                        #else
                            // A rule made on a Mac names a Mac app, so the link opens here.
                            case .browser:
                                if !Self.openTab(address, in: tabs) { links.rejected = true }
                        #endif
                        case nil:
                            if !Self.openTab(address, in: tabs, authorization: authorization, loopback: loopback) {
                                links.rejected = true
                            }
                        }
                    }
                }
                .onDisappear {
                    routing?.cancel()
                }
                .overlay(alignment: .bottom) {
                    if links.rejected && !blocked {
                        HStack {
                            Label("Couldn’t open an incoming link.", systemImage: "link.badge.plus")
                            Button("Dismiss") { links.rejected = false }
                        }
                        .foregroundStyle(theme.ink)
                        .padding(Theme.inset)
                        .background(theme.surface, in: RoundedRectangle(cornerRadius: Theme.inset))
                        .padding(Theme.margin)
                    }
                }
        } else {
            content
        }
    }
}
