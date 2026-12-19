import WebKit

/// A one-document receiver for a fixed unread-count signal with no website text.
final class PageSignals: NSObject, WKScriptMessageHandlerWithReply {
    private weak var view: WKWebView?
    private let channel = "plume" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
    private let world = WKContentWorld.world(name: "Plume.Unread")
    private let site: String
    private let accepts: () -> Bool
    private let received: () -> Void
    private var live = false
    private var last: ContinuousClock.Instant?

    /// Binds one selected document to a nameless activity callback.
    ///
    /// - Parameters:
    ///   - view: The owning ordinary page.
    ///   - site: The verified authority presented to the owner.
    ///   - accepts: A fresh document identity and trust check.
    ///   - received: A bounded signal with no untrusted payload.
    init(view: WKWebView, site: String, accepts: @escaping () -> Bool, received: @escaping () -> Void) {
        self.view = view
        self.site = site
        self.accepts = accepts
        self.received = received
    }

    /// Installs one observer in an isolated main frame only after explicit consent.
    ///
    /// - Returns: Whether the document still holds this observer.
    func start() async -> Bool {
        guard let view, !live, accepts() else { return false }
        live = true
        view.configuration.userContentController.addScriptMessageHandler(self, contentWorld: world, name: channel)
        let script = """
            const title = document.head?.querySelector('title');
            if (!title || window !== window.top) return false;
            function count() {
                const first = title.firstChild;
                if (!first || first.nodeType !== Node.TEXT_NODE) return 0;
                const match = first.substringData(0, 16).match(/^\\s*[\\[(]([0-9]{1,6})[\\])]/);
                return match ? Number(match[1]) : 0;
            }
            let current = count(), next = 0;
            const observer = new MutationObserver(() => {
                const previous = current;
                current = count();
                if (current <= previous || performance.now() < next) return;
                next = performance.now() + 30000;
                window.webkit.messageHandlers[channel].postMessage("unread").catch(() => observer.disconnect());
            });
            observer.observe(title, {subtree: true, childList: true, characterData: true});
            globalThis[channel] = observer;
            return true;
            """
        let result = try? await view.callAsyncJavaScript(
            script, arguments: ["channel": channel], in: nil,
            contentWorld: world)
        guard result as? Bool == true, live, !Task.isCancelled, accepts() else { stop(); return false }
        return true
    }

    /// Disconnects the native channel synchronously and removes the isolated observer.
    func stop() {
        guard live else { return }
        live = false
        guard let view else { return }
        view.configuration.userContentController.removeScriptMessageHandler(forName: channel, contentWorld: world)
        view.callAsyncJavaScript(
            "globalThis[channel]?.disconnect(); delete globalThis[channel];",
            arguments: ["channel": channel], in: nil, in: world, completionHandler: nil)
    }

    /// Checks an isolated, fixed-size signal before handing it to the rate limiter.
    ///
    /// - Parameters:
    ///   - expected: The granted authority.
    ///   - sender: The frame's verified authority.
    ///   - main: Whether the sender owns the top document.
    ///   - active: Whether this exact channel remains bound to a verified document.
    ///   - text: The untrusted message.
    /// - Returns: True only for the fixed wire value.
    static func allows(_ expected: String, sender: String?, main: Bool, active: Bool, text: String) -> Bool {
        active && main && expected == sender && text.utf8.count == 6 && text == "unread"
    }

    func userContentController(
        _ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
        replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void
    ) {
        let now = ContinuousClock.now
        guard live, let view, message.webView === view, message.world === world, message.name == channel,
            userContentController === view.configuration.userContentController,
            last.map({ $0.duration(to: now) >= .seconds(30) }) ?? true,
            let text = message.body as? String
        else { replyHandler(false, nil); return }
        let origin = message.frameInfo.securityOrigin
        let port = origin.port == 0 || origin.port == 443 ? "" : ":\(origin.port)"
        guard origin.protocol == "https", (0...65535).contains(origin.port),
            Self.allows(
                site, sender: origin.host.lowercased() + port, main: message.frameInfo.isMainFrame,
                active: accepts(), text: text)
        else { replyHandler(false, nil); return }
        last = now
        received()
        replyHandler(true, nil)
    }
}
