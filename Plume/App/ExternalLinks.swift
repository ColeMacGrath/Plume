import SwiftUI

/// Holds only checked links delivered to a single ordinary window, including during recovery.
@Observable final class IncomingLinks {
    /// The bounded queue awaiting a ready document.
    var pending: [WebAddress] = []
    /// Whether an invalid or excessive incoming request needs an explanation.
    var rejected = false

    /// Validates an incoming link before retaining it in memory.
    ///
    /// - Parameter url: The untrusted URL delivered by the system.
    func receive(_ url: URL) {
        guard pending.count < 16, let address = ExternalLinks.destination(url) else {
            rejected = true
            return
        }
        pending.append(address)
    }
}

/// Routes checked web links only to an ordinary browser scene.
struct ExternalLinks: ViewModifier {
    /// The destination window.
    let tabs: TabsModel
    /// Whether a decision or transition is pending.
    let blocked: Bool
    /// The bounded incoming queue shared by ordinary windows.
    let mini: MiniLinks
    /// The explicit rules to apply before loading a temporary document.
    let rules: LinkRulesModel
    @State private var routing: Task<Void, Never>?
    /// A scene identity used only for queue ownership.
    let owner: UUID
    /// The source space’s script restrictions.
    let scripts: ScriptPolicy?
    /// Opens a committed preview in a user-selected space.
    let join: (WebAddress, UUID) async -> Bool
    @Environment(\.openWindow) private var openWindow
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

    func body(content: Content) -> some View {
        if !tabs.isPrivate, let links {
            content
                .onChange(of: tabs.ready && !blocked && !links.pending.isEmpty && routing == nil, initial: true) {
                    guard tabs.ready, !blocked, !links.pending.isEmpty, routing == nil else { return }
                    let address = links.pending.removeFirst()
                    routing = Task {
                        defer { routing = nil }
                        await rules.load()
                        guard !Task.isCancelled else { return }
                        guard rules.ready, !rules.busy else { links.rejected = true; return }
                        switch rules.match(address) {
                        case .space(let id):
                            if !(await join(address, id)) { links.rejected = true }
                        case .browser(let app):
                            if !(await LinkApplications.open(address, in: app)) { links.rejected = true }
                        case nil:
                            if mini.enqueue(address, owner: owner, scripts: scripts, open: join) {
                                openWindow(id: "mini")
                            } else {
                                links.rejected = true
                            }
                        }
                    }
                }
                .onDisappear {
                    routing?.cancel(); mini.clear(owner)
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
