import CryptoKit
import Foundation
import Testing
import WebKit
@testable import Plume

/// Creates and uses made-up passkeys in memory, with a software key instead of Touch ID.
@MainActor @Suite(.serialized) struct PasskeyTests {
    private final class Page {
        let status = PageNavigation()
        let storage = WebKitStorage(preview: UUID())
        let bridge = PasskeyBridge()
        let view: WKWebView

        init() async throws {
            let address = try #require(AddressInput.destination("login.birds.example"))
            status.privacyStore = storage
            status.location = .web(address, secure: true)
            status.canAnswer = { true }
            let configuration = WKWebViewConfiguration()
            bridge.install(in: configuration.userContentController)
            view = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), configuration: configuration)
            bridge.attach(view)
            bridge.requested = { [passkeys = status.passkeys] text, origin, clicked in
                await passkeys.answer(text, origin: origin, clicked: clicked)
            }
            view.loadHTMLString("<title>Page</title>", baseURL: URL(string: "https://login.birds.example/"))
            let deadline = ContinuousClock.now + .seconds(6)
            while view.isLoading, .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
            try #require(!view.isLoading)
        }

        /// Runs a page script while a pretend person answers the next card.
        func run(_ script: String, answer: @escaping (PasskeyPrompt) -> String?) async throws -> [String: Any] {
            let panels = status.panels
            let person = Task {
                while !Task.isCancelled {
                    if let question = panels.question, case .passkey(let prompt) = question.kind {
                        panels.finish(question, value: answer(prompt))
                    }
                    try? await Task.sleep(for: .milliseconds(20))
                }
            }
            defer { person.cancel() }
            let result = try await view.callAsyncJavaScript(
                """
                const bytes = value => new Uint8Array(value).toBase64({alphabet: 'base64url', omitPadding: true});
                const challenge = new Uint8Array([7, 8, 9]);
                try { \(script) } catch (error) { return {error: error.name}; }
                """, arguments: [:], in: nil, contentWorld: .page)
            return try #require(result as? [String: Any])
        }

        func create(_ options: String = "", algorithms: String = "-7") async throws -> [String: Any] {
            try await run(
                """
                const made = await navigator.credentials.create({publicKey: {challenge, rp: {name: 'Birds' \(options)},
                    user: {id: new Uint8Array([1, 2]), name: 'robin', displayName: 'Robin'},
                    pubKeyCredParams: [\(algorithms)].map(alg => ({type: 'public-key', alg}))}});
                return {id: made.id, data: bytes(made.response.getAuthenticatorData()),
                    object: bytes(made.response.attestationObject), key: bytes(made.response.getPublicKey() || []),
                    client: bytes(made.response.clientDataJSON), real: made instanceof PublicKeyCredential,
                    json: JSON.stringify(made)};
                """
            ) { if case .create = $0 { "" } else { nil } }
        }

        func use(_ options: String = "") async throws -> [String: Any] {
            try await run(
                """
                const used = await navigator.credentials.get({publicKey: {challenge \(options)}});
                return {id: used.id, data: bytes(used.response.authenticatorData),
                    client: bytes(used.response.clientDataJSON), signature: bytes(used.response.signature),
                    user: bytes(used.response.userHandle)};
                """
            ) { if case .choose(let found) = $0 { found.first?.id.base64URL } else { nil } }
        }

        func close() { bridge.detach() }
    }

    private func bytes(_ answer: [String: Any], _ key: String) throws -> Data {
        let text = try #require(answer[key] as? String)
        return try #require(Data(base64URL: text))
    }

    /// Checks a sign-in the way a website does, for both kinds of signature.
    @Test(arguments: [("-7, -257", SavedPasskey.Algorithm.classic), ("-7, -49", .quantum)])
    func signsForWebsite(algorithms: String, expected: SavedPasskey.Algorithm) async throws {
        let page = try await Page()
        defer { page.close() }
        let made = try await page.create(", id: 'birds.example'", algorithms: algorithms)
        #expect(made["real"] as? Bool == true && (made["json"] as? String)?.contains("attestationObject") == true)
        let saved = try #require(page.storage.logins?.passkeys.first)
        #expect(saved.site == "birds.example" && saved.algorithm == expected && saved.name == "robin")

        let data = try bytes(made, "data")
        #expect(data.prefix(32) == Data(SHA256.hash(data: Data("birds.example".utf8))))
        // Present, verified, able to move to another device, and carrying a new credential.
        #expect(data[32] == 0x4D && data[33..<37] == Data([0, 0, 0, 0]) && data[37..<53] == Data(count: 16))
        #expect(data[53] == 0 && data[54] == 32 && data[55..<87] == saved.id)

        let used = try await page.use(", rpId: 'birds.example'")
        #expect(used["id"] as? String == saved.id.base64URL)
        #expect(try bytes(used, "user") == Data([1, 2]))
        let client = try bytes(used, "client")
        #expect(
            String(data: client, encoding: .utf8)
                == #"{"type":"webauthn.get","challenge":"BwgJ","origin":"https://login.birds.example","crossOrigin":false}"#
        )
        let signed = try bytes(used, "data") + Data(SHA256.hash(data: client))
        let signature = try bytes(used, "signature")
        switch expected {
        case .classic:
            let key = try P256.Signing.PublicKey(derRepresentation: bytes(made, "key"))
            #expect(key.isValidSignature(try P256.Signing.ECDSASignature(derRepresentation: signature), for: signed))
            #expect(data.suffix(32) == key.rawRepresentation.suffix(32))
        case .quantum:
            let key = try MLDSA65.PublicKey(rawRepresentation: data.suffix(1952))
            #expect(key.isValidSignature(signature, for: signed))
            // {1: 7, 3: -49, -1: 1952 bytes}
            #expect(data[87..<96] == Data([0xA3, 0x01, 0x07, 0x03, 0x38, 0x30, 0x20, 0x59, 0x07]))
        }
    }

    /// A refusal must not tell the page whether a passkey exists.
    @Test func refusesQuietly() async throws {
        let page = try await Page()
        defer { page.close() }
        #expect(try await page.create(", id: 'example'")["error"] as? String == "SecurityError")
        #expect(try await page.create(", id: 'stars.example'")["error"] as? String == "SecurityError")
        #expect(try await page.create(algorithms: "-257")["error"] as? String == "NotSupportedError")
        #expect(page.storage.logins?.passkeys.isEmpty == true)
        #expect(try await page.use()["error"] as? String == "NotAllowedError")
        _ = try await page.create()
        let refused = try await page.run(
            "await navigator.credentials.get({publicKey: {challenge}}); return {};"
        ) { _ in nil }
        #expect(refused["error"] as? String == "NotAllowedError")
        page.status.canAnswer = { false }
        #expect(try await page.use()["error"] as? String == "NotAllowedError")
    }

    @Test(
        arguments: [
            (nil, "login.birds.example", "login.birds.example"),
            ("birds.example", "login.birds.example", "birds.example"),
            ("birds.example", "birds.example:8443", "birds.example"), ("birds.co.uk", "www.birds.co.uk", "birds.co.uk"),
            ("co.uk", "birds.co.uk", nil), ("uk", "birds.co.uk", nil), ("github.io", "birds.github.io", nil),
            ("stars.example", "birds.example", nil), ("irds.example", "birds.example", nil),
            ("www.birds.example", "birds.example", nil), ("Birds.example", "login.birds.example", nil),
            ("", "birds.example", nil), ("0.0.1", "127.0.0.1", nil), (nil, "127.0.0.1", nil), (nil, "[::1]", nil),
            ("birds.example; Path=/x", "login.birds.example", nil),
            ("localhost", "birds.localhost", nil), ("localhost", "localhost", "localhost"),
        ] as [(String?, String, String?)])
    func ownsOnlyItsDomain(claimed: String?, page: String, owner: String?) throws {
        let site = claimed.map { #","site":"\#($0)""# } ?? ""
        let request = try #require(PasskeyRequest.read(#"{"id":1,"kind":"get","challenge":"BwgJ"\#(site)}"#))
        #expect(request.owner(on: page) == owner)
    }

    @Test func rejectsMalformedRequests() {
        for text in [
            "", "{}", #"{"id":1,"kind":"get"}"#, #"{"id":1,"kind":"get","challenge":""}"#,
            #"{"id":1,"kind":"steal","challenge":"BwgJ"}"#, #"{"id":1,"kind":"get","challenge":"%%%"}"#,
            #"{"id":1,"kind":"create","challenge":"BwgJ","user":""}"#,
            // Creating has to ask, so it can't wait quietly behind a field.
            #"{"id":1,"kind":"create","challenge":"BwgJ","user":"AQI","name":"robin","algorithms":[-7],"conditional":true}"#,
            #"{"id":1,"kind":"get","challenge":"BwgJ","credentials":["#
                + Array(repeating: #""AQ""#, count: 257).joined(separator: ",") + "]}",
            #"{"id":1,"kind":"get","challenge":"BwgJ","name":""# + String(repeating: "a", count: 70000) + #""}"#,
        ] { #expect(PasskeyRequest.read(text) == nil) }
    }

    /// A page chooses its request numbers, and can use one twice.
    @Test func answersRepeatedNumbers() async throws {
        let page = PageNavigation()
        let storage = WebKitStorage(preview: UUID())
        let address = try #require(AddressInput.destination("birds.example"))
        page.privacyStore = storage
        page.location = .web(address, secure: true)
        page.canAnswer = { true }
        let text = #"{"id":1,"kind":"get","challenge":"BwgJ","conditional":true}"#
        let calls = (0..<3).map { _ in
            Task { await page.passkeys.answer(text, origin: "https://birds.example", clicked: true) }
        }
        try await Task.sleep(for: .milliseconds(300))
        // The page repeats its number while Touch ID is open for the first request.
        let vault = try #require(storage.logins)
        let passkey = SavedPasskey(
            id: Data([9]), site: "birds.example", user: Data([1]), name: "robin", algorithm: .classic)
        #expect(await vault.save(passkey, key: try PasskeyKey(.classic)))
        #expect(page.passkeys.suggestions == [passkey])
        // Return never accepts a passkey, even after the arrow keys chose it. The list stays for a click.
        page.login.offer(LoginField(x: 10, y: 10, width: 200, height: 24, named: true, secret: false))
        page.login.move(1)
        try await Task.sleep(for: Theme.answerDelay)
        #expect(page.login.passkeys == [passkey] && page.login.confirm() && page.login.field != nil)
        page.login.hide()
        let picked = Task { await page.passkeys.use(passkey) }
        let repeated = Task { await page.passkeys.answer(text, origin: "https://birds.example", clicked: true) }
        await picked.value
        try await Task.sleep(for: .milliseconds(100))
        page.replacedDocument()
        #expect(await repeated.value == PasskeyAnswer.refused(.notAllowed))
        for call in calls {
            let answer = await call.value
            #expect(answer == PasskeyAnswer.refused(.notAllowed))
        }
    }

    @Test func showsPlainNames() throws {
        let name = "robin\u{202E}\n" + String(repeating: "a", count: 600)
        let data = try JSONSerialization.data(withJSONObject: [
            "id": 1, "kind": "create", "challenge": "BwgJ", "user": "AQI", "name": name, "algorithms": [-7],
        ])
        let request = try #require(PasskeyRequest.read(String(decoding: data, as: UTF8.self)))
        #expect(request.name?.count == 256 && request.name?.hasPrefix("robin  aaa") == true)
    }

    /// A page that replaces the browser's own functions can't break or read a request.
    @Test func survivesReplacedFunctions() async throws {
        let page = try await Page()
        defer { page.close() }
        _ = try await page.view.callAsyncJavaScript(
            "JSON.parse = JSON.stringify = () => { throw new Error('page'); }; return true;", arguments: [:], in: nil,
            contentWorld: .page)
        let refused = try await page.run(
            "await navigator.credentials.get({publicKey: {challenge}}); return {};"
        ) { _ in nil }
        #expect(refused["error"] as? String == "NotAllowedError")
    }

    /// A sealed passkey survives reopening, and one from another space or after a refusal doesn't open.
    @Test func sealsPrivateKey() async throws {
        let folder = URL.temporaryDirectory.appending(path: "Plume passkeys " + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let cipher = try StorageCipher(account: UUID(), key: SymmetricKey(size: .bits256))
        let space = UUID()
        func vault(refuses: Bool = false) async -> LoginVault {
            let vault = LoginVault(
                file: LoginFile(
                    space: space, directory: folder, cipher: cipher, keys: FakeLoginKeys(refuses: refuses)))
            await vault.prepare()
            return vault
        }
        let first = await vault()
        for algorithm in [SavedPasskey.Algorithm.classic, .quantum] {
            let key = try PasskeyKey(algorithm)
            let passkey = SavedPasskey(
                id: Data([UInt8(-algorithm.rawValue)]), site: "birds.example", user: Data([1]), name: "robin",
                algorithm: algorithm)
            #expect(await first.save(passkey, key: key))
            // The same account keeps only its newest passkey.
            #expect(first.passkeys == [passkey])
            #expect(await vault().key(for: passkey)?.representation == key.representation)
            #expect(await vault(refuses: true).key(for: passkey) == nil)
            let renamed = SavedPasskey(
                id: passkey.id, site: "stars.example", user: passkey.user, name: passkey.name, algorithm: algorithm)
            #expect(await vault().key(for: renamed) == nil)
        }
        let last = try #require(first.passkeys.first)
        await first.remove(last)
        #expect(await vault().passkeys.isEmpty)
    }
}
