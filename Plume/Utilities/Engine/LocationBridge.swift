import WebKit

/// Connects a website's location calls to Plume in a WebKit page.
///
/// macOS lets an app grant location to a web view, but WebKit there has no source of positions, so a granted page would
/// wait forever. A small function in the page's own world therefore replaces the calls, and Plume keeps refusing
/// WebKit's own requests. As in ``PasskeyBridge``, the function reaches Plume only through a randomly named event to an
/// isolated listener. `LocationScript.h` holds the same function for Chromium.
final class LocationBridge: NSObject, WKScriptMessageHandler {
    /// What one document needs right now.
    struct Request: Equatable {
        /// The isolated listener's random name for its document, which the page never sees.
        let document: String
        /// The document's own HTTPS authority, from WebKit.
        let site: String
        /// Whether the page still wants the position.
        let needed: Bool
        /// Whether the page asked for the best accuracy.
        let precise: Bool
        /// Whether anybody can see the page.
        let visible: Bool
    }

    private let channel = "location" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
    private let world = WKContentWorld.world(name: "Plume.Location")
    private weak var view: WKWebView?
    /// Receives each change in what the current document needs.
    var requested: ((Request) -> Void)?

    /// The function shared with Chromium.
    ///
    /// Its argument tells Plume whether the page needs the position, and how exactly. It returns the function that
    /// receives Plume's answers.
    static let source = """
        (send => {
            const box = globalThis.Geolocation?.prototype, permissions = globalThis.Permissions?.prototype;
            // A site can turn location off for its own pages. The engine's own calls then refuse.
            if (location.protocol !== 'https:' || !globalThis.isSecureContext || !box || !permissions ||
                document.featurePolicy?.allowsFeature('geolocation') === false) return;
            const {setTimeout, clearTimeout} = globalThis, now = Date.now, {query} = permissions, calls = new Map();
            let count = 0, state = 'prompt', running = false, sharp = false, live = false, last = null, watched = [];
            const become = value => {
                if (state === value) return;
                state = value;
                watched = watched.filter(item => item.deref());
                for (const item of watched) item.deref()?.dispatchEvent(new Event('change'));
            };
            const make = (type, values) => {
                // An engine can add fields, such as WebKit's floor. Its own getter would throw here, so those are unknown.
                const all = {};
                for (const [name, {get}] of Object.entries(Object.getOwnPropertyDescriptors(type.prototype)))
                    if (get) all[name] = null;
                Object.assign(all, values);
                return Object.defineProperty(Object.create(type.prototype, Object.fromEntries(
                    Object.entries(all).map(([name, value]) => [name, {value, enumerable: true}]))),
                    'toJSON', {value: () => ({...all})});
            };
            const fault = (code, message) => make(GeolocationPositionError, {code, message});
            const tell = (callback, value) => { if (callback) queueMicrotask(() => callback(value)); };
            const rest = () => {
                if (!calls.size) {
                    if (running) send(false, false);
                    running = sharp = false;
                    return;
                }
                const precise = [...calls.values()].some(call => call.precise);
                if (running && precise === sharp) return;
                running = true;
                live = false;
                sharp = precise;
                send(true, precise);
            };
            const drop = id => {
                clearTimeout(calls.get(id)?.timer);
                calls.delete(id);
                rest();
            };
            // The time a page allows starts once it has permission, not while the person decides.
            const limit = (id, call) => {
                if (state !== 'granted' || !(call.limit < 2 ** 31) || call.timer) return;
                call.timer = setTimeout(() => {
                    if (call.once) drop(id);
                    tell(call.fail, fault(3, 'Timeout expired'));
                }, call.limit);
            };
            const ask = (done, fail, options, once) => {
                if (typeof done !== 'function' || (fail != null && typeof fail !== 'function'))
                    throw new TypeError('A location callback must be a function.');
                const id = ++count, precise = Boolean(options?.enableHighAccuracy);
                // While another call is listening, its newest reading is where the Mac is. The next comes only after it moves.
                const current = running && live && (sharp || !precise);
                if (last && state === 'granted' && (current || now() - last.timestamp <= Number(options?.maximumAge))) {
                    tell(done, last);
                    if (once) return id;
                }
                const call = {
                    done, fail, once, precise,
                    limit: Math.max(0, Number(options?.timeout ?? Infinity))
                };
                calls.set(id, call);
                limit(id, call);
                rest();
                return id;
            };
            const replace = (target, name, value) => Object.defineProperty(target, name,
                {value, writable: true, enumerable: true, configurable: true});
            replace(box, 'getCurrentPosition', {getCurrentPosition(success, error = null, options = {}) {
                ask(success, error, options, true);
            }}.getCurrentPosition);
            replace(box, 'watchPosition', {watchPosition(success, error = null, options = {}) {
                return ask(success, error, options, false);
            }}.watchPosition);
            replace(box, 'clearWatch', {clearWatch(id) {
                if (calls.get(id)?.once === false) drop(id);
            }}.clearWatch);
            replace(permissions, 'query', {async query(item) {
                const status = await query.call(this, item);
                if (item?.name !== 'geolocation') return status;
                watched = watched.filter(item => item.deref()).slice(-31);
                watched.push(new WeakRef(status));
                // The engine also announces its own answers, such as a refused frame. Only Plume's count here.
                status.addEventListener('change', event => { if (event.isTrusted) event.stopImmediatePropagation(); });
                return Object.defineProperty(status, 'state', {get: () => state, enumerable: true});
            }}.query);
            // Plume stops with the document. A page that comes back from history has to ask again.
            addEventListener('pageshow', event => {
                if (!event.persisted) return;
                become('prompt');
                running = false;
                last = null;
                rest();
            });
            return (kind, latitude, longitude, accuracy, altitude, altitudeAccuracy, heading, speed, timestamp) => {
                if (kind === 'allowed' || kind === 'position') become('granted');
                if (kind === 'allowed') return calls.forEach((call, id) => limit(id, call));
                const refused = kind === 'denied';
                if (kind === 'position') {
                    live = true;
                    last = make(GeolocationPosition, {timestamp, coords: make(GeolocationCoordinates,
                        {latitude, longitude, accuracy, altitude, altitudeAccuracy, heading, speed})});
                } else if (refused) {
                    become('denied');
                    running = false;
                    last = null;
                }
                for (const [id, call] of [...calls]) {
                    clearTimeout(call.timer);
                    if (refused || call.once) calls.delete(id);
                    if (kind === 'position') tell(call.done, last);
                    else tell(call.fail, refused ? fault(1, 'User denied Geolocation') : fault(2, 'Position unavailable'));
                }
                rest();
            };
        })
        """

    /// Installs the function and its listener in main frames only.
    ///
    /// Embedded frames keep WebKit's own calls, which Plume refuses.
    ///
    /// - Parameter controller: The fresh content controller for a single view.
    func install(in controller: WKUserContentController) {
        let page = """
            (() => {
                const target = document, send = Function.prototype.call.bind(EventTarget.prototype.dispatchEvent);
                const Make = CustomEvent, {parse, stringify} = JSON;
                const receive = \(Self.source)((needed, precise) =>
                    send(target, new Make('\(channel)Ask', {detail: stringify([needed, precise])})));
                if (receive) target.addEventListener('\(channel)Answer', event => receive(...parse(event.detail)));
            })();
            """
        let listener = """
            (() => {
                const id = crypto.randomUUID();
                let needed = false, precise = false;
                const tell = () => window.webkit.messageHandlers.\(channel)
                    .postMessage([id, needed, precise, document.visibilityState === 'visible']);
                document.addEventListener('\(channel)Ask', event => {
                    [needed, precise] = JSON.parse(event.detail).map(Boolean);
                    tell();
                });
                document.addEventListener('visibilitychange', () => { if (needed) tell(); });
                // Plume calls this in the document that is open now, which may no longer be the one that asked.
                globalThis.\(channel) = (name, answer) => {
                    if (name === id) document.dispatchEvent(
                        new CustomEvent('\(channel)Answer', {detail: JSON.stringify(answer)}));
                };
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

    /// Removes the channel when the owning page closes.
    func detach() {
        view?.configuration.userContentController.removeScriptMessageHandler(forName: channel, contentWorld: world)
        view = nil
        requested = nil
    }

    /// Hands an answer to the document that asked, if it is still open.
    ///
    /// - Parameters:
    ///   - answer: Permission, a reading, or a reason there is none.
    ///   - document: The listener's name for the document.
    func send(_ answer: SiteLocation.Answer, to document: String) {
        // Values travel as arguments and never become source text.
        view?.callAsyncJavaScript(
            "globalThis[channel]?.(id, answer)",
            arguments: ["channel": channel, "id": document, "answer": Self.values(answer)], in: nil, in: world)
    }

    /// The arguments for the shared function: a kind, then the reading's values in the order it expects.
    private static func values(_ answer: SiteLocation.Answer) -> [Any] {
        switch answer {
        case .allowed: return ["allowed"]
        case .update(.denied): return ["denied"]
        case .update(.unavailable): return ["unavailable"]
        case .update(.position(let place)):
            let optional = [place.altitude, place.altitudeAccuracy, place.heading, place.speed]
            return ["position", place.latitude, place.longitude, place.accuracy]
                + optional.map { $0.map { $0 as Any } ?? NSNull() }
                + [(place.date.timeIntervalSince1970 * 1000).rounded()]
        }
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        let origin = message.frameInfo.securityOrigin
        guard let view, message.webView === view, message.world === world, message.name == channel,
            message.frameInfo.isMainFrame, origin.protocol == "https",
            let parts = message.body as? [Any], parts.count == 4, let document = parts[0] as? String,
            UUID(uuidString: document) != nil, let needed = parts[1] as? Bool, let precise = parts[2] as? Bool,
            let visible = parts[3] as? Bool
        else { return }
        let port = origin.port == 0 || origin.port == 443 ? "" : ":\(origin.port)"
        requested?(
            Request(
                document: document, site: origin.host.lowercased() + port, needed: needed, precise: precise,
                visible: visible))
    }
}
