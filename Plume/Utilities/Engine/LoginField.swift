import WebKit

/// A focused website field that belongs to an existing login.
struct LoginField: Equatable {
    /// Where the field is, in points from the page's top leading corner.
    let bounds: CGRect
    /// Whether the login has a visible name field.
    let named: Bool
    /// Whether the login has a visible password field.
    let secret: Bool

    /// Checks a description that a page could have forged.
    ///
    /// The result is nil for an empty login or for bounds that can't be on screen.
    ///
    /// - Parameters:
    ///   - x: The leading edge.
    ///   - y: The top edge.
    ///   - width: The field's width.
    ///   - height: The field's height.
    ///   - named: Whether there is a name field.
    ///   - secret: Whether there is a password field.
    init?(x: Double, y: Double, width: Double, height: Double, named: Bool, secret: Bool) {
        guard named || secret, [x, y, width, height].allSatisfy(\.isFinite), abs(x) <= 16384, abs(y) <= 16384,
            (1...16384).contains(width), (1...4096).contains(height)
        else { return nil }
        bounds = CGRect(x: x, y: y, width: width, height: height)
        self.named = named
        self.secret = secret
    }
}

/// Finds the login a person is about to fill in a WebKit page and fills it after their decision.
///
/// The script lives in an isolated world of the main document. It reports positions, and reads a name and password
/// only when the person submits what they typed. `LoginScript.h` holds the same rules for Chromium, and one set of
/// tests checks both.
final class LoginFields: NSObject, WKScriptMessageHandler {
    private let channel = "login" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
    private let world = WKContentWorld.world(name: "Plume.Login")
    private weak var view: WKWebView?
    /// Receives the focused field, or nil once it should no longer offer anything.
    var changed: ((LoginField?) -> Void)?
    /// Receives an arrow key's step while a field is on offer, or zero for Return on a chosen row.
    var moved: ((Int) -> Void)?
    /// Receives a typed name and password as the person submits them, with the document's own origin.
    var submitted: ((_ name: String, _ password: String, _ origin: String) -> Void)?

    /// The rules shared with Chromium: an object that finds and fills the login around the focused field.
    static let rules = """
        (() => {
            const tokens = field => (field.getAttribute('autocomplete') || '').toLowerCase().split(/\\s+/);
            const other = field => tokens(field).some(token =>
                token === 'new-password' || token === 'one-time-code' || token.startsWith('cc-'));
            const shown = field => {
                const box = field.getBoundingClientRect();
                const wide = Math.max(innerWidth, document.documentElement.scrollWidth);
                if (field.disabled || field.readOnly || box.width < 40 || box.height < 12 ||
                    box.right + scrollX <= 0 || box.bottom + scrollY <= 0 || box.x + scrollX >= wide ||
                    !field.checkVisibility({opacityProperty: true, visibilityProperty: true})) return false;
                // A page can also hide a field from the eye and leave it in place.
                let solid = 1;
                for (let node = field; node; node = node.assignedSlot || node.parentElement || node.getRootNode().host) {
                    const style = getComputedStyle(node);
                    solid *= style.opacity;
                    if (solid < 0.3 || (style.clipPath !== 'none' && node === field) ||
                        /opacity\\((0*\\.[0-2]\\d*|0+)\\)/.test(style.filter)) return false;
                }
                return true;
            };
            // Whether something else covers the whole field. Its own label may lie on top.
            const reachable = field => {
                const box = field.getBoundingClientRect(), y = box.y + box.height / 2;
                // Scrolling can still bring it on screen, where the person sees it.
                if (y < 0 || y > innerHeight || box.right < 0 || box.x > innerWidth) return true;
                return [box.x + 8, box.x + box.width / 2, box.right - 8].some(x => {
                    const top = field.getRootNode().elementFromPoint(x, y);
                    return top === field || top?.closest?.('label')?.control === field;
                });
            };
            const login = () => {
                let field = document.activeElement;
                while (field?.shadowRoot?.activeElement) field = field.shadowRoot.activeElement;
                if (!(field instanceof HTMLInputElement) || !shown(field) || other(field)) return null;
                const scope = field.form ? field.form.elements : field.getRootNode().querySelectorAll('input');
                if (scope.length > 500) return null;
                const all = [...scope].filter(node => node instanceof HTMLInputElement && shown(node));
                const texts = all.filter(node => ['text', 'email', 'tel'].includes(node.type) && !other(node));
                const secrets = all.filter(node => node.type === 'password');
                const usable = secrets.filter(node => !other(node));
                const known = usable.filter(node => tokens(node).includes('current-password'));
                // Two unnamed passwords mean a new account or a password change.
                const secret = known.length === 1 ? known[0] : secrets.length === 1 ? usable[0] : null;
                let name = null;
                if (secret) {
                    const before = texts.filter(node =>
                        node.compareDocumentPosition(secret) & Node.DOCUMENT_POSITION_FOLLOWING);
                    // A form that asks for more than a name is probably a new account.
                    if (known.length !== 1 && before.length > 2) return null;
                    name = before.find(node => tokens(node).includes('username')) || before.at(-1) || null;
                } else if (!secrets.length && texts.includes(field) && tokens(field).includes('username')) {
                    name = field;
                }
                return field === secret || field === name ? {field, name, secret: secret || null} : null;
            };
            const everything = () => {
                let field = document.activeElement;
                while (field?.shadowRoot?.activeElement) field = field.shadowRoot.activeElement;
                const scope = field?.form ? field.form.elements : (field?.getRootNode() || document).querySelectorAll('input');
                return scope.length > 500 ? [] : [...scope].filter(node => node instanceof HTMLInputElement);
            };
            const write = (field, text) => {
                field.focus({preventScroll: true});
                Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(field, text);
                field.dispatchEvent(new InputEvent('input',
                    {bubbles: true, composed: true, inputType: 'insertReplacementText'}));
                field.dispatchEvent(new Event('change', {bubbles: true}));
            };
            let filling = false, offered = null;
            return {
                find() {
                    // The focus also returns after Touch ID, which must not change what was offered.
                    if (filling || !navigator.userActivation.isActive) return null;
                    const found = login();
                    offered = found && [found.name, found.secret].every(node => !node || reachable(node)) ? found : null;
                    if (!offered) return null;
                    const box = found.field.getBoundingClientRect(), lens = window.visualViewport;
                    return [(box.x - lens.offsetLeft) * lens.scale, (box.y - lens.offsetTop) * lens.scale,
                        box.width * lens.scale, box.height * lens.scale, !!found.name, !!found.secret];
                },
                // Another password field anywhere on screen means the login is still open.
                asks() {
                    return [...document.querySelectorAll('input[type=password]')].slice(0, 50).some(shown);
                },
                // Reads what was typed only as the person submits it.
                collect() {
                    const all = everything();
                    const secrets = all.filter(node => node.type === 'password' && node.value && shown(node) &&
                        !tokens(node).some(token => token === 'one-time-code' || token.startsWith('cc-')));
                    const texts = all.filter(node => ['text', 'email', 'tel'].includes(node.type) && node.value);
                    const user = texts.find(node => tokens(node).includes('username'));
                    if (!secrets.length) return user && login()?.name === user ? [user.value, '', location.origin] : null;
                    const current = secrets.filter(node => tokens(node).includes('current-password'));
                    const last = secrets.at(-1);
                    // A new password has to be typed twice. Otherwise only a named current one is clear.
                    const secret = secrets.length === 1 || last.value === secrets.at(-2).value ? last :
                        current.length === 1 && secrets.length === 2 ? secrets.find(node => node !== current[0]) : null;
                    if (!secret) return null;
                    const before = texts.filter(node => shown(node) && !other(node) &&
                        node.compareDocumentPosition(secrets[0]) & Node.DOCUMENT_POSITION_FOLLOWING);
                    const name = user || before.findLast(node => node.type === 'email') || before.at(-1);
                    return [name ? name.value : '', secret.value, location.origin];
                },
                fill(name, secret, origin) {
                    // The page may have moved to another site since the person decided, or swapped the fields.
                    const found = location.origin === origin ? login() : null;
                    if (!found || !offered || found.name !== offered.name || found.secret !== offered.secret) return false;
                    // Moving between the fields must not offer the login again.
                    filling = true;
                    if (found.name && name) write(found.name, name);
                    if (found.secret && secret) write(found.secret, secret);
                    filling = false;
                    return true;
                }
            };
        })()
        """

    /// Installs the isolated listener in main frames.
    ///
    /// - Parameter controller: The fresh content controller for a single view.
    func install(in controller: WKUserContentController) {
        let source = """
            (() => {
                const rules = \(Self.rules);
                const post = value => window.webkit.messageHandlers.\(channel).postMessage(value);
                let offered = false, picking = false;
                const offer = event => {
                    // Return also sends a click, to the submit button.
                    const field = event.composedPath()[0];
                    if (!event.isTrusted || (event.type === 'click' && !field.matches?.('input:focus'))) return;
                    const found = rules.find();
                    if (!found) return hide();
                    offered = true;
                    watch.disconnect();
                    watch.observe(field);
                    post(found);
                };
                const hide = () => {
                    if (!offered) return;
                    offered = picking = false;
                    watch.disconnect();
                    post(null);
                };
                // A page can take the field away without moving the focus.
                const watch = new ResizeObserver(([entry]) => { if (!entry.target.isConnected) hide(); });
                for (const name of ['focusin', 'click']) window.addEventListener(name, offer, true);
                for (const name of ['focusout', 'input', 'scroll', 'pagehide'])
                    window.addEventListener(name, hide, {capture: true, passive: true});
                window.addEventListener('resize', hide);
                window.visualViewport?.addEventListener('resize', hide);
                window.addEventListener('keydown', event => {
                    if (!offered || !event.isTrusted) return;
                    const plain = !event.altKey && !event.ctrlKey && !event.metaKey && !event.shiftKey &&
                        !event.isComposing;
                    const step = {ArrowDown: 1, ArrowUp: -1}[event.key];
                    if (plain && (step || (picking && event.key === 'Enter'))) {
                        event.preventDefault();
                        event.stopImmediatePropagation();
                        if (step) picking = true;
                        post(step || 0);
                    } else {
                        hide();
                    }
                }, true);
                // A login is read only after typing in one of its fields, at the moment it is submitted.
                let typed = false;
                window.addEventListener('input', event => {
                    if (event.isTrusted && event.composedPath()[0] instanceof HTMLInputElement) typed = true;
                }, {capture: true, passive: true});
                const submit = event => {
                    if (!typed || !event.isTrusted || (event.type === 'keydown' && event.key !== 'Enter')) return;
                    const found = rules.collect();
                    if (found) post(found);
                };
                for (const name of ['pointerdown', 'keydown'])
                    window.addEventListener(name, submit, {capture: true, passive: true});
                Object.defineProperty(globalThis, Symbol.for('Plume.login'), {value: rules});
            })();
            """
        controller.add(self, contentWorld: world, name: channel)
        controller.addUserScript(
            WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: world))
    }

    /// Binds the receiver before the first load.
    ///
    /// - Parameter view: The web view using this receiver's private controller.
    func attach(_ view: WKWebView) {
        self.view = view
    }

    /// Fills the login around the field that still has the focus.
    ///
    /// - Parameters:
    ///   - name: The chosen name, or an empty text to leave that field alone.
    ///   - password: The chosen password, or an empty text to leave that field alone.
    ///   - origin: The only origin that may receive them.
    /// - Returns: False when the page no longer shows the login.
    func fill(name: String, password: String, origin: String) async -> Bool {
        guard let view else { return false }
        // Arguments never become source text.
        let result = try? await view.callAsyncJavaScript(
            "return globalThis[Symbol.for('Plume.login')]?.fill(name, password, origin) === true",
            arguments: ["name": name, "password": password, "origin": origin], in: nil, contentWorld: world)
        guard result as? Bool == true else { return false }
        (view as? any ShieldedPage)?.resumeInput()
        return true
    }

    /// Asks whether a password field is still on screen.
    ///
    /// - Returns: Nil when the page can't answer.
    func showsPassword() async -> Bool? {
        let result = try? await view?.callAsyncJavaScript(
            "return globalThis[Symbol.for('Plume.login')]?.asks()", arguments: [:], in: nil, contentWorld: world)
        return result as? Bool
    }

    /// Removes the channel when the owning page closes.
    func detach() {
        view?.configuration.userContentController.removeScriptMessageHandler(forName: channel, contentWorld: world)
        view = nil
        changed = nil
        moved = nil
        submitted = nil
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let view, message.webView === view, message.world === world, message.name == channel,
            message.frameInfo.isMainFrame
        else { return }
        if let step = message.body as? Int, (-1...1).contains(step) { return moved?(step) ?? () }
        if let typed = message.body as? [String], typed.count == 3 {
            return submitted?(typed[0], typed[1], typed[2]) ?? ()
        }
        guard let parts = message.body as? [NSNumber], parts.count == 6 else { return changed?(nil) ?? () }
        let zoom = view.pageZoom
        changed?(
            LoginField(
                x: parts[0].doubleValue * zoom, y: parts[1].doubleValue * zoom, width: parts[2].doubleValue * zoom,
                height: parts[3].doubleValue * zoom, named: parts[4].boolValue, secret: parts[5].boolValue))
    }
}
