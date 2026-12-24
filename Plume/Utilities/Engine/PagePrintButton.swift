import WebKit

/// Lets a website's Print button open the Mac's print panel.
///
/// WebKit ignores `window.print()` in apps and offers no public callback. A small function in the page's own world
/// dispatches a randomly named event. An isolated listener passes it on, so the page never sees Plume's channel.
final class PagePrintButton: NSObject, WKScriptMessageHandler {
    private let channel = "print" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
    private let world = WKContentWorld.world(name: "Plume.Print")
    private weak var view: WKWebView?
    private var waiting = false
    /// Receives one request after the document has finished loading.
    var requested: (() -> Void)?

    /// Installs the function and its listener in main frames only.
    ///
    /// A website may ask once by itself, as tickets and receipts do. After that each request needs its own trusted
    /// click or key press in the last five seconds. A new page counts as hidden until its window is on screen, so one request from a hidden
    /// page waits until the person can see the page.
    ///
    /// - Parameter controller: The fresh content controller for a single view.
    func install(in controller: WKUserContentController) {
        let event = channel + "Event"
        let page = """
            (() => {
                const target = document, send = EventTarget.prototype.dispatchEvent, Make = Event;
                const call = Function.prototype.call.bind(send);
                // plume-allow: JavaScript's window.print for the system panel. Nothing is logged.
                window.print = {print() { call(target, new Make('\(event)')); }}.print;
            })();
            """
        let listener = """
            (() => {
                let asked = false, held = false, pressed = -Infinity;
                const press = event => { if (event.isTrusted) pressed = performance.now(); };
                window.addEventListener('pointerdown', press, true);
                window.addEventListener('keydown', press, true);
                const send = () => {
                    held = document.visibilityState !== 'visible';
                    if (!held) window.webkit.messageHandlers.\(channel).postMessage(true);
                };
                document.addEventListener('\(event)', () => {
                    if (asked && performance.now() - pressed > 5000) return;
                    // One press opens one panel.
                    if (asked) pressed = -Infinity;
                    asked = true;
                    send();
                });
                document.addEventListener('visibilitychange', () => { if (held) send(); });
                window.addEventListener('pagehide', () => { held = false; });
            })();
            """
        controller.add(self, contentWorld: world, name: channel)
        controller.addUserScript(
            WKUserScript(source: listener, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: world))
        controller.addUserScript(
            WKUserScript(source: page, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
    }

    /// Binds the receiver before the first load.
    ///
    /// - Parameter view: The web view using this receiver's private controller.
    func attach(_ view: WKWebView) {
        self.view = view
    }

    /// Drops a request that the previous document was still waiting to make.
    func committed() {
        waiting = false
    }

    /// Passes on a request made while the document was still loading.
    func finished() {
        guard waiting else { return }
        waiting = false
        requested?()
    }

    /// Removes the channel when the owning page closes.
    func detach() {
        view?.configuration.userContentController.removeScriptMessageHandler(forName: channel, contentWorld: world)
        view = nil
        requested = nil
        waiting = false
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let view, message.webView === view, message.world === world, message.name == channel,
            message.frameInfo.isMainFrame, message.body as? Bool == true
        else { return }
        if view.isLoading { waiting = true } else { requested?() }
    }
}
