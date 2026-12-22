// Plume's fixed function for a website's passkey calls, the same as PasskeyBridge in the app.
//
// The renderer helper runs it once in each main HTTPS document, before the page's own scripts. Its argument sends text
// to Plume and returns a promise. The browser process adds the document's address, so a page can't choose its origin.

#ifndef PLUME_PASSKEY_SCRIPT_H_
#define PLUME_PASSKEY_SCRIPT_H_

#ifdef __cplusplus

namespace plume {

inline constexpr char kPasskeyScript[] = R"JS(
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
)JS";

}  // namespace plume

#endif  // __cplusplus

#endif  // PLUME_PASSKEY_SCRIPT_H_
