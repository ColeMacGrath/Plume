import WebKit

/// Records edits and single-use click timing in an isolated world without reading what the person entered.
///
/// The main document owns its flag in an isolated world. A child frame, including a
/// cross-origin editor, can only set a warning flag on the owning web view.
final class PageEdits: NSObject, WKScriptMessageHandler {
    private let channel = "edit" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
    private let world = WKContentWorld.world(name: "Plume.Edits")
    private weak var view: WKWebView?
    private var childEdited = false

    /// Installs edit observers per frame and a one-use click observer in each frame.
    ///
    /// - Parameter controller: The fresh content controller for a single view.
    func install(in controller: WKUserContentController) {
        let source = """
            (() => {
                let edited = false;
                const child = window !== window.top;
                const signal = () => window.webkit.messageHandlers.\(channel).postMessage('edit');
                const mark = event => {
                    if (!event.isTrusted || edited) return;
                    if (event.target instanceof HTMLMediaElement ||
                        (event.target instanceof HTMLInputElement && event.target.type === 'range')) return;
                    edited = true;
                    window.removeEventListener('input', mark, true);
                    window.removeEventListener('change', mark, true);
                    if (child) signal();
                };
                window.addEventListener('input', mark, true);
                window.addEventListener('change', mark, true);
                if (child) {
                    window.addEventListener('pageshow', event => {
                        if (event.isTrusted && event.persisted && edited) signal();
                    });
                } else {
                    Object.defineProperty(globalThis, Symbol.for('Plume.edited'), {value: () => edited});
                }
                // No page message, text or stored URL. Consume at most once, only for a new-window request.
                let clicked = null;
                window.addEventListener('click', event => {
                    if (!event.isTrusted || event.button !== 0) return;
                    clicked = performance.now();
                }, true);
                const reset = () => { clicked = null; };
                window.addEventListener('pagehide', reset, true);
                window.addEventListener('blur', reset, true);
                Object.defineProperty(globalThis, Symbol.for('Plume.takeClick'), {value: () => {
                    const recent = clicked !== null && performance.now() - clicked <= 500;
                    reset();
                    return recent && document.visibilityState === 'visible' && document.hasFocus();
                }});
            })();
            """
        controller.add(self, contentWorld: world, name: channel)
        controller.addUserScript(
            WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world))
    }

    /// Binds the receiver before the first load.
    ///
    /// - Parameter view: The web view using this receiver’s private controller.
    func attach(_ view: WKWebView) {
        self.view = view
    }

    /// Clears the previous child signal only when a new main document actually commits.
    func committed() {
        childEdited = false
    }

    /// Removes the isolated message channel when the owning page closes.
    func detach() {
        view?.configuration.userContentController.removeScriptMessageHandler(forName: channel, contentWorld: world)
        view = nil
        childEdited = false
    }

    /// Consumes one recent trusted click from the visible document that requested a new tab.
    ///
    /// - Parameters:
    ///   - page: The requesting page, checked again after the script returns.
    ///   - frame: The exact source supplied by WebKit. Detached frames fail closed.
    /// - Returns: False for a stale, synthetic, hidden or already consumed interaction.
    func takeClick(_ page: WKWebView, in frame: WKFrameInfo) async -> Bool {
        guard page === view, frame.webView === page else { return false }
        let result = try? await page.evaluateJavaScript(
            "globalThis[Symbol.for('Plume.takeClick')]?.() === true", in: frame, contentWorld: world)
        return !Task.isCancelled && page === view && result as? Bool == true
    }

    /// Checks for editing, sensitive controls and embedded content without reading values.
    ///
    /// - Parameter page: The exact document requesting a temporary card.
    /// - Returns: True only when both the installed observer and the isolated check agree.
    func allowsPicture(_ page: WKWebView) async -> Bool {
        guard #available(macOS 27, *), page === view, !childEdited, !Task.isCancelled else { return false }
        // Never grant the persistent edit observer or click channel access to closed roots.
        // Stop at the host even if the component is empty.
        let configuration = WKContentWorld.Configuration()
        configuration.allowAccessingClosedShadowRoots = true
        let check = """
            (() => {
                if (document.designMode === 'on' || document.readyState !== 'complete') return false;
                const sensitive = 'iframe,frame,object,embed,[contenteditable],textarea,select,' +
                    'input:not([type=hidden]):not([type=search]),[autocomplete*="cc-" i],' +
                    '[autocomplete~="one-time-code" i],[autocomplete*="password" i],' +
                    '[autocomplete~="username" i],[autocomplete~="webauthn" i]';
                const nodes = document.createTreeWalker(document, NodeFilter.SHOW_ELEMENT);
                let count = 0;
                for (let node = nodes.nextNode(); node; node = nodes.nextNode()) {
                    if (++count > 12000 || node.shadowRoot || node.matches(sensitive)) return false;
                }
                return true;
            })()
            """
        let result = try? await page.evaluateJavaScript(
            check, in: nil, contentWorld: WKContentWorld(configuration: configuration))
        guard result as? Bool == true, !Task.isCancelled else { return false }
        return await isClean(page) && !Task.isCancelled
    }

    /// Checks the current document immediately before a navigation decision.
    ///
    /// - Parameter page: The document on whose behalf navigation was requested.
    /// - Returns: True only if the observer installed successfully and no frame signaled an edit.
    func isClean(_ page: WKWebView) async -> Bool {
        guard page === view, !childEdited else { return false }
        let result = try? await page.evaluateJavaScript(
            "globalThis[Symbol.for('Plume.edited')]?.() === false", in: nil, contentWorld: world)
        return page === view && !childEdited && result as? Bool == true
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard !childEdited, let view, message.webView === view, message.frameInfo.webView === view,
            !message.frameInfo.isMainFrame, message.name == channel, message.world === world,
            userContentController === view.configuration.userContentController,
            let signal = message.body as? String, signal.utf8.count == 4, signal == "edit"
        else { return }
        childEdited = true
    }
}
