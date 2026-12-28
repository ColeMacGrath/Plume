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
    /// Independent destinations for an image nested in a link.
    struct Targets {
        let link: WebAddress?
        let image: WebAddress?
        let frame: WKFrameInfo
        let instant = ContinuousClock.now
    }
    private var contextLink: Targets?
    private var expiry: Task<Void, Never>?

    /// Consumes the trusted click once, within its original view and one second.
    func takeContextLink() -> Targets? {
        defer { clearContextLink() }
        guard let targets = contextLink, targets.instant.duration(to: .now) < .seconds(1),
            let view, targets.frame.webView === view
        else { return nil }
        return targets
    }

    private func clearContextLink() {
        expiry?.cancel()
        expiry = nil
        contextLink = nil
    }

    /// Checks only the HTTPS path for an explicit sign-in step.
    ///
    /// - Parameter url: The committed top-level location.
    /// - Returns: False for ambiguous routes such as a query containing a login link.
    static func signInRoute(_ url: URL) -> Bool {
        guard url.scheme == "https", url.host() != nil else { return false }
        return url.path(percentEncoded: true).lowercased().split(separator: "/").contains {
            ["signin", "sign-in", "login", "log-in", "sign_in"].contains($0)
        }
    }

    /// Installs edit observers per frame and a one-use click observer in each frame.
    ///
    /// - Parameter controller: The fresh content controller for a single view.
    func install(in controller: WKUserContentController) {
        let source = """
            (() => {
                let edited = false;
                let searched = false;
                let otherEdit = false;
                let credentialForm = null;
                let verificationEdit = false;
                let identifierEdit = false;
                let emailOnly = true;
                let advance = null;
                let enter = null;
                const child = window !== window.top;
                const challenge = () => !child && location.origin === 'https://accounts.google.com' &&
                    /^[/](?:v[0-9]+[/])?signin[/](?:v[0-9]+[/])?challenge(?:[/]|$)/.test(location.pathname);
                const signal = () => window.webkit.messageHandlers.\(channel).postMessage('edit');
                // Only explicit search controls qualify. Never infer intent from a name, placeholder or value.
                const isSearch = field => field instanceof HTMLInputElement &&
                    (field.type === 'search' || (field.type === 'text' &&
                        (field.matches('[role="searchbox" i],[enterkeyhint="search" i]') ||
                         field.closest('search,[role="search" i]')))) &&
                    field.matches(':not([autocomplete]),[autocomplete=""],[autocomplete=off i],[autocomplete=on i]') &&
                    !field.matches(':autofill');
                const mark = event => {
                    if (!event.isTrusted || otherEdit) return;
                    if (event.target instanceof HTMLMediaElement ||
                        (event.target instanceof HTMLInputElement && event.target.type === 'range')) return;
                    enter = advance = null;
                    const field = event.target;
                    if (!child && isSearch(field)) {
                        searched = true;
                        return;
                    }
                    edited = true;
                    if (!child && field instanceof HTMLInputElement && challenge() &&
                        field.matches('#totpPin,#idvPin,[autocomplete~="one-time-code" i]')) {
                        verificationEdit = true;
                        return;
                    }
                    if (!child && field instanceof HTMLInputElement && !field.form &&
                        location.origin === 'https://accounts.google.com' &&
                        (field.type === 'password' || field.type === 'email' ||
                         field.matches('[autocomplete~="username" i],[autocomplete~="current-password" i]'))) {
                        identifierEdit = true;
                        return;
                    }
                    if (!child && field instanceof HTMLInputElement && field.form &&
                        (field.type === 'password' || field.type === 'email' ||
                         field.matches('[autocomplete~="username" i],[autocomplete~="current-password" i],' +
                                       '[autocomplete~="one-time-code" i]')) &&
                        (!credentialForm || credentialForm === field.form)) {
                        credentialForm = field.form;
                        if (field.type !== 'email' || field.matches('[autocomplete~="username" i]')) emailOnly = false;
                        return;
                    }
                    otherEdit = true;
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
                    Object.defineProperty(globalThis, Symbol.for('Plume.edited'), {value: (advancing, signIn, leaving) => {
                        const clickedNext = advance !== null && performance.now() - advance <= 3000;
                        enter = advance = null;
                        // Search still blocks previews and automatic actions. Any other edit keeps the warning.
                        if (searched) return edited || !leaving;
                        const eligible = verificationEdit ? challenge() :
                            (identifierEdit ? signIn : credentialForm && (!emailOnly || signIn));
                        return edited && !(advancing && eligible && !otherEdit && clickedNext &&
                            document.visibilityState === 'visible' && document.hasFocus());
                    }});
                }
                // No page message, text or stored URL. Consume at most once, only for a new-window request.
                let clicked = null;
                window.addEventListener('click', event => {
                    if (!event.isTrusted || event.button !== 0) return;
                    clicked = performance.now();
                    enter = advance = null;
                    if (child || !edited || otherEdit || !(event.target instanceof Element) ||
                        event.target.closest(':disabled,[aria-disabled="true"]')) return;
                    if (verificationEdit) {
                        const next = event.target.closest('#totpNext,#idvPreregisteredPhoneNext,#idvPreregisteredEmailNext');
                        if (challenge() && next && !next.matches(':disabled,[aria-disabled="true"]') &&
                            !event.target.closest(':disabled,[aria-disabled="true"]')) advance = clicked;
                        return;
                    }
                    if (location.origin === 'https://accounts.google.com' &&
                        event.target.closest('#identifierNext,#passwordNext')) {
                        advance = clicked;
                        return;
                    }
                    if (!credentialForm) return;
                    const button = event.target.closest('button,input[type="submit"],input[type="image"]');
                    if (!button || button.disabled || button.form !== credentialForm) return;
                    if (button.type === 'submit' || button.type === 'image') advance = clicked;
                }, true);
                window.addEventListener('keydown', event => {
                    enter = null;
                    if (!event.isTrusted || event.key !== 'Enter' || event.isComposing || child || otherEdit ||
                        !credentialForm || !(event.target instanceof HTMLInputElement) ||
                        event.target.form !== credentialForm) return;
                    enter = performance.now();
                }, true);
                window.addEventListener('submit', event => {
                    if (event.isTrusted && enter !== null && performance.now() - enter <= 500 &&
                        credentialForm && event.target === credentialForm && !otherEdit) advance = enter;
                    enter = null;
                }, true);
                window.addEventListener('contextmenu', event => {
                    if (!event.isTrusted) return;
                    const path = event.composedPath();
                    const link = path.find(node => node instanceof HTMLAnchorElement);
                    const image = path.find(node => node instanceof HTMLImageElement);
                    const href = link && link.protocol === 'https:' && !link.username && !link.password ? link.href : '';
                    const src = image && image.currentSrc || '';
                    window.webkit.messageHandlers.\(channel).postMessage({
                        link: href.length <= 8192 ? href : '',
                        image: src.length <= 8192 && src.startsWith('https:') ? src : ''
                    });
                }, true);
                const reset = () => { clicked = null; enter = advance = null; };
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
        clearContextLink()
        childEdited = false
    }

    /// Removes the isolated message channel when the owning page closes.
    func detach() {
        view?.configuration.userContentController.removeScriptMessageHandler(forName: channel, contentWorld: world)
        view = nil
        clearContextLink()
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
    /// - Parameters:
    ///   - page: The exact document requesting a temporary card.
    ///   - sidebar: Inspect readable descendants for a transient live card.
    /// - Returns: True only when both the installed observer and the isolated check agree.
    func allowsPicture(_ page: WKWebView, sidebar: Bool = false) async -> Bool {
        guard #available(macOS 27, *), page === view, !childEdited, !Task.isCancelled else { return false }
        // Never grant the persistent edit observer or click channel access to closed roots.
        // Only the disposable picture check can inspect a component.
        let configuration = WKContentWorld.Configuration()
        configuration.allowAccessingClosedShadowRoots = true
        let check = """
            (() => {
                const sidebar = \(sidebar);
                const sensitive = 'input[type=password i],input[type=email i],:autofill,' +
                    '[autocomplete*="cc-" i],[autocomplete~="one-time-code" i],' +
                    '[autocomplete*="password" i],[autocomplete~="username" i],[autocomplete~="webauthn" i]';
                const input = 'textarea,input:not([type=hidden])';
                const editor = sidebar ? '[contenteditable]:not([contenteditable=false i]),[role=textbox i]' :
                    'select,[contenteditable]';
                const controls = ['button', 'submit', 'reset', 'checkbox', 'radio', 'range'];
                function untouchedControl(node) {
                    if (!sidebar || !node.matches('input:not([type]),input[type=text i],input[type=search i],textarea'))
                        return false;
                    if (!node.matches(':not([autocomplete]),[autocomplete=""],[autocomplete=off i],[autocomplete=on i]'))
                        return false;
                    return node.matches(':placeholder-shown') || node.getClientRects().length === 0;
                }
                let remaining = 12000;
                function safe(root, depth) {
                    if (depth > 12) return false;
                    if (root.nodeType === Node.DOCUMENT_NODE &&
                        (root.designMode === 'on' || root.readyState !== 'complete')) return false;
                    const nodes = document.createTreeWalker(root, NodeFilter.SHOW_ELEMENT);
                    for (let node = nodes.nextNode(); node; node = nodes.nextNode()) {
                        if (--remaining < 0 || node.matches(sensitive)) return false;
                        if (node.matches('object,embed') && (!sidebar || node.getClientRects().length)) return false;
                        if (node.matches(editor) && !(sidebar && (
                            node.matches('div[contenteditable=true i]:empty,div[contenteditable=""]:empty') ||
                            (node.isContentEditable && node.childNodes.length === 1 && node.firstChild.nodeName === 'BR') ||
                            (!node.hasAttribute('contenteditable') && untouchedControl(node))))) return false;
                        if (sidebar && node.matches('input[type=file i]') && !node.getClientRects().length) continue;
                        if (node.matches(input) && !(sidebar && controls.includes(node.type)) &&
                            !untouchedControl(node)) return false;
                        // WebKit implements native text controls with its own editable shadow tree.
                        // These elements cannot host an author shadow tree. Check their host above.
                        if (sidebar && node.matches('input,textarea,select,button,video,audio')) continue;
                        const shadow = node.shadowRoot;
                        if (shadow && (!sidebar || !safe(shadow, depth + 1))) return false;
                        if (node.matches('iframe,frame')) {
                            // Frame visibility can change between the inspection and capture.
                            if (!sidebar || node.hasAttribute('sandbox')) return false;
                            const child = node.contentDocument;
                            if (!child || child.contentType !== 'text/html') return false;
                            const url = child.URL;
                            // contentDocument is available only if the parent can read the frame.
                            if (url !== 'about:srcdoc' && url !== 'about:blank') {
                                if (!url.startsWith('https://') || child.location.origin !== location.origin ||
                                    /login|log-in|sign[-_]?in|password|passkey|auth|checkout|payment|token=|code=|accounts[.]|sso[.]/i
                                        .test(decodeURIComponent(url))) return false;
                            }
                            if (!safe(child, depth + 1)) return false;
                        }
                    }
                    return true;
                }
                return safe(document, 0);
            })()
            """
        let result = try? await page.evaluateJavaScript(
            check, in: nil, contentWorld: WKContentWorld(configuration: configuration))
        guard result as? Bool == true, !Task.isCancelled else { return false }
        return await isClean(page) && !Task.isCancelled
    }

    /// Checks for trusted edits in the current document without reading field values.
    ///
    /// - Parameters:
    ///   - page: The document being checked.
    ///   - leaving: Only the leave decision may disregard a search query on its own.
    ///   - advancing: Whether a foreground HTTPS form may consume a recent trusted credential submission.
    /// - Returns: Whether this action can proceed. A child edit or a failed check always returns false.
    func isClean(_ page: WKWebView, leaving: Bool = false, advancing: Bool = false) async -> Bool {
        guard page === view, !childEdited else { return false }
        let signIn = page.url.map(Self.signInRoute) == true
        let result = try? await page.evaluateJavaScript(
            "globalThis[Symbol.for('Plume.edited')]?.(\(advancing), \(signIn), \(leaving)) === false",
            in: nil, contentWorld: world)
        return page === view && !childEdited && result as? Bool == true
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let view, message.webView === view, message.frameInfo.webView === view,
            message.name == channel, message.world === world,
            userContentController === view.configuration.userContentController
        else { return }
        if let payload = message.body as? [String: String] {
            clearContextLink()
            let link = TransferPolicy.menuTarget(payload["link"])
            let image = TransferPolicy.menuTarget(payload["image"])
            guard link != nil || image != nil else { return }
            contextLink = Targets(link: link, image: image, frame: message.frameInfo)
            expiry = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                self?.contextLink = nil
            }
            return
        }
        guard !childEdited, !message.frameInfo.isMainFrame, message.body as? String == "edit" else { return }
        childEdited = true
    }
}
