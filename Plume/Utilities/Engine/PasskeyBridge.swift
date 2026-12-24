import WebKit

/// Connects a website's passkey calls to Plume in a WebKit page.
///
/// macOS gives passkeys to web views only for an app's own domains, or with an entitlement for browsers that Apple
/// grants to organizations. A small function in the page's own world therefore replaces the two calls. It sends each
/// request through a randomly named event to an isolated listener, as ``PagePrintButton`` does, so the page never sees
/// Plume's channel. `PasskeyScript.h` holds the same function for Chromium.
final class PasskeyBridge: NSObject, WKScriptMessageHandlerWithReply {
    private let channel = "passkey" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
    private let world = WKContentWorld.world(name: "Plume.Passkey")
    private weak var view: WKWebView?
    /// Receives a request with the document's origin and whether the person just used the page, then answers it.
    var requested: ((_ text: String, _ origin: String, _ clicked: Bool) async -> String)?

    /// The function shared with Chromium.
    ///
    /// Its argument sends text to Plume and returns a promise for the answer.
    static let source = """
        (send => {
            const Key = globalThis.PublicKeyCredential, box = globalThis.CredentialsContainer?.prototype;
            if (!globalThis.isSecureContext || !Key || !box) return;
            const {create, get} = box, {parse, stringify} = JSON, Bytes = Uint8Array, Fault = DOMException;
            const encode = value => (ArrayBuffer.isView(value) ?
                new Bytes(value.buffer, value.byteOffset, value.byteLength) : new Bytes(value))
                .toBase64({alphabet: 'base64url', omitPadding: true});
            const decode = text => Bytes.fromBase64(text, {alphabet: 'base64url'}).buffer;
            let count = 0;
            const run = (request, signal) => new Promise((resolve, reject) => {
                if (signal?.aborted) return reject(signal.reason);
                const id = ++count;
                const stop = () => {
                    send(stringify({id, kind: 'cancel'}));
                    reject(signal.reason);
                };
                signal?.addEventListener('abort', stop, {once: true});
                send(stringify({...request, id})).then(text => {
                    signal?.removeEventListener('abort', stop);
                    const answer = parse(text);
                    if (answer.error) reject(new Fault('The request was not completed.', answer.error));
                    else resolve(answer);
                });
            });
            const make = (type, values) => Object.create(type.prototype, Object.fromEntries(
                Object.entries(values).map(([name, value]) => [name, {value, enumerable: true}])));
            const finish = (answer, response, fields, extensions) => {
                const rawId = decode(answer.id);
                return make(Key, {
                    id: answer.id, rawId, type: 'public-key', authenticatorAttachment: 'platform', response,
                    getClientExtensionResults: () => ({...extensions}),
                    toJSON: () => ({
                        id: answer.id, rawId: answer.id, type: 'public-key', authenticatorAttachment: 'platform',
                        response: {...fields}, clientExtensionResults: {...extensions}
                    })
                });
            };
            const list = items => items ? [...items].map(item => encode(item.id)) : null;
            const replace = (name, value) => Object.defineProperty(box, name,
                {value, writable: true, enumerable: true, configurable: true});
            replace('create', {async create(options) {
                const key = options?.publicKey;
                if (!key) return create.call(this, options);
                if (options.mediation === 'conditional' ||
                    key.authenticatorSelection?.authenticatorAttachment === 'cross-platform')
                    throw new Fault('The request was not completed.', 'NotAllowedError');
                const answer = await run({
                    kind: 'create', site: key.rp.id ?? null, challenge: encode(key.challenge),
                    user: encode(key.user.id), name: `${key.user.name || key.user.displayName || ''}`.slice(0, 256),
                    algorithms: [...key.pubKeyCredParams].map(item => Number(item.alg)),
                    credentials: list(key.excludeCredentials)
                }, options.signal);
                const publicKeyAlgorithm = Number(answer.algorithm);
                const response = make(AuthenticatorAttestationResponse, {
                    clientDataJSON: decode(answer.client), attestationObject: decode(answer.object),
                    getAuthenticatorData: () => decode(answer.data), getTransports: () => ['internal'],
                    getPublicKey: () => answer.key ? decode(answer.key) : null,
                    getPublicKeyAlgorithm: () => publicKeyAlgorithm
                });
                return finish(answer, response, {
                    clientDataJSON: answer.client, attestationObject: answer.object, authenticatorData: answer.data,
                    transports: ['internal'], publicKeyAlgorithm, ...(answer.key ? {publicKey: answer.key} : {})
                }, key.extensions?.credProps ? {credProps: {rk: true}} : {});
            }}.create);
            replace('get', {async get(options) {
                const key = options?.publicKey;
                if (!key) return get.call(this, options);
                const answer = await run({
                    kind: 'get', site: key.rpId ?? null, challenge: encode(key.challenge),
                    credentials: list(key.allowCredentials), conditional: options.mediation === 'conditional'
                }, options.signal);
                const response = make(AuthenticatorAssertionResponse, {
                    clientDataJSON: decode(answer.client), authenticatorData: decode(answer.data),
                    signature: decode(answer.signature), userHandle: decode(answer.user)
                });
                return finish(answer, response, {
                    clientDataJSON: answer.client, authenticatorData: answer.data, signature: answer.signature,
                    userHandle: answer.user
                }, {});
            }}.get);
            const say = (name, value) => Object.defineProperty(Key, name,
                {value: {async [name]() { return value; }}[name], writable: true, configurable: true});
            say('isUserVerifyingPlatformAuthenticatorAvailable', true);
            say('isConditionalMediationAvailable', true);
            say('getClientCapabilities', {
                conditionalCreate: false, conditionalGet: true, hybridTransport: false,
                passkeyPlatformAuthenticator: true, relatedOrigins: false, signalAllAcceptedCredentials: false,
                signalCurrentUserDetails: false, signalUnknownCredential: false,
                userVerifyingPlatformAuthenticator: true
            });
        })
        """

    /// Installs the function and its listener in main frames only.
    ///
    /// Embedded frames keep WebKit's own refusal, because their site isn't the one Plume shows.
    ///
    /// - Parameter controller: The fresh content controller for a single view.
    func install(in controller: WKUserContentController) {
        let page = """
            (() => {
                const target = document, send = Function.prototype.call.bind(EventTarget.prototype.dispatchEvent);
                const Make = CustomEvent, {parse, stringify} = JSON, waiting = new Map();
                let count = 0;
                target.addEventListener('\(channel)Answer', event => {
                    const [id, text] = parse(event.detail);
                    waiting.get(id)?.(text);
                    waiting.delete(id);
                });
                \(Self.source)(text => new Promise(resolve => {
                    waiting.set(++count, resolve);
                    send(target, new Make('\(channel)Ask', {detail: stringify([count, text])}));
                }));
            })();
            """
        let listener = """
            document.addEventListener('\(channel)Ask', async event => {
                const [id, text] = JSON.parse(event.detail);
                const answer = await window.webkit.messageHandlers.\(channel)
                    .postMessage([text, navigator.userActivation.isActive]).catch(() => '{"error":"NotAllowedError"}');
                document.dispatchEvent(new CustomEvent('\(channel)Answer', {detail: JSON.stringify([id, answer])}));
            });
            """
        controller.addScriptMessageHandler(self, contentWorld: world, name: channel)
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

    func userContentController(
        _ controller: WKUserContentController, didReceive message: WKScriptMessage
    ) async -> (Any?, String?) {
        let refused = PasskeyAnswer.refused(.notAllowed)
        let origin = message.frameInfo.securityOrigin
        guard let view, message.webView === view, message.world === world, message.name == channel,
            message.frameInfo.isMainFrame, origin.protocol == "https", let requested,
            let parts = message.body as? [Any], parts.count == 2, let text = parts[0] as? String,
            let clicked = parts[1] as? Bool
        else { return (refused, nil) }
        let port = origin.port == 0 || origin.port == 443 ? "" : ":\(origin.port)"
        return (await requested(text, "https://\(origin.host)\(port)", clicked), nil)
    }
}
