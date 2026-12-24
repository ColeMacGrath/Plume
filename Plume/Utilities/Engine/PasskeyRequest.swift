import CryptoKit
import Foundation

/// A website's request to create or use a passkey, checked before anything is shown.
///
/// The page controls every field. Its origin never comes from here. The engine supplies it.
nonisolated struct PasskeyRequest: Decodable, Equatable, Sendable {
    /// What the page called.
    enum Kind: String, Decodable, Sendable {
        /// `navigator.credentials.create`.
        case create
        /// `navigator.credentials.get`.
        case get
        /// The page gave up on an earlier call.
        case cancel
    }

    /// A reason to refuse, named like the web's own errors.
    enum Refusal: String, Error {
        /// Anything the person or Plume declined, without telling the page why.
        case notAllowed = "NotAllowedError"
        /// A domain the page doesn't belong to.
        case security = "SecurityError"
        /// No signature kind in common.
        case notSupported = "NotSupportedError"
        /// The account already has a passkey here.
        case invalidState = "InvalidStateError"
    }

    /// The page's number for this call.
    let id: Int
    /// What the page called.
    let kind: Kind
    /// The domain the passkey belongs to, or nil for the page's own host.
    let site: String?
    /// The challenge to sign.
    let challenge: Data
    /// The site's identifier for the account.
    let user: Data?
    /// The account's name.
    let name: String?
    /// The accepted signature kinds in the page's order.
    let algorithms: [Int]?
    /// The passkeys to accept or to avoid.
    let credentials: [Data]?
    /// Whether to wait silently until the person picks a passkey under a login field.
    let conditional: Bool

    /// The most bytes a request may have.
    static let largest = 65536

    private enum Key: CodingKey { case id, kind, site, challenge, user, name, algorithms, credentials, conditional }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        func bytes(_ text: String, _ range: ClosedRange<Int>) throws -> Data {
            guard let data = Data(base64URL: text), range.contains(data.count) else { throw Refusal.notAllowed }
            return data
        }
        id = try values.decode(Int.self, forKey: .id)
        kind = try values.decode(Kind.self, forKey: .kind)
        site = try values.decodeIfPresent(String.self, forKey: .site)
        challenge =
            kind == .cancel ? Data() : try bytes(values.decode(String.self, forKey: .challenge), 1...4096)
        user = try values.decodeIfPresent(String.self, forKey: .user).map { try bytes($0, 1...64) }
        // The name is only shown and saved. Marks that hide or reorder text have no place in a question.
        name = try values.decodeIfPresent(String.self, forKey: .name).map {
            String(PageQuestion.clean($0).trimmingCharacters(in: .whitespaces).prefix(256))
        }
        algorithms = try values.decodeIfPresent([Int].self, forKey: .algorithms)
        // Leaving some out would hide an account, or create a second passkey for one that has it.
        let listed = try values.decodeIfPresent([String].self, forKey: .credentials)
        guard listed?.count ?? 0 <= 256 else { throw Refusal.notAllowed }
        credentials = try listed?.map { try bytes($0, 1...1023) }
        conditional = try values.decodeIfPresent(Bool.self, forKey: .conditional) ?? false
        // Creating always needs its own question.
        guard !conditional || kind == .get else { throw Refusal.notAllowed }
    }

    /// Reads a page's message.
    ///
    /// - Parameter text: JSON written by ``PasskeyBridge``.
    /// - Returns: Nil for a malformed or oversized message.
    static func read(_ text: String) -> PasskeyRequest? {
        guard text.utf8.count <= largest else { return nil }
        return try? JSONDecoder().decode(PasskeyRequest.self, from: Data(text.utf8))
    }

    /// The domain that owns the passkey, when the page may speak for it.
    ///
    /// - Parameter authority: The verified HTTPS authority of the page.
    /// - Returns: Nil for a numeric address. Otherwise the page's host, or a parent domain that isn't shared by unrelated sites such as `co.uk`.
    func owner(on authority: String) -> String? {
        guard let host = URL(string: "https://" + authority)?.host()?.lowercased(),
            !host.allSatisfy({ $0.isNumber || $0 == "." }), !host.contains(":")
        else { return nil }
        guard let site, site != host else { return host }
        guard site == site.lowercased(), site.contains("."), site.utf8.count <= 253, host.hasSuffix("." + site),
            Self.registrable(site, host)
        else { return nil }
        return site
    }

    /// Suffixes with unrelated owners that Apple’s list doesn’t have.
    private static let shared: Set<String> = ["local", "glitch.me"]

    /// Asks the system's cookie rules whether a parent domain belongs to one owner.
    ///
    /// Apple keeps the list of shared suffixes current and offers no other public way to read it. The store lives only
    /// in memory during this call.
    ///
    /// - Parameters:
    ///   - site: The parent domain.
    ///   - host: A name below it.
    /// - Returns: False for a suffix that unrelated sites share, such as `co.uk`.
    static func registrable(_ site: String, _ host: String) -> Bool {
        guard !shared.contains(site), let store = URLSessionConfiguration.ephemeral.httpCookieStorage,
            let page = URL(string: "https://\(host)/"), let sibling = URL(string: "https://plume-check.\(site)/")
        else { return false }
        let cookies = HTTPCookie.cookies(
            withResponseHeaderFields: ["Set-Cookie": "check=1; Domain=\(site); Path=/; Secure"], for: page)
        store.cookieAcceptPolicy = .always
        store.setCookies(cookies, for: page, mainDocumentURL: page)
        return store.cookies(for: sibling)?.isEmpty == false
    }

    /// Finds the domain that a host's owner registered.
    ///
    /// - Parameter host: A lowercase ASCII name, not a numeric address.
    /// - Returns: The shortest parent domain with one owner, or the host itself when it has none.
    static func domain(of host: String) -> String {
        let labels = host.split(separator: ".")
        // No shared suffix comes near this many labels, so a long made-up name can’t make the search expensive.
        for count in 2..<max(3, min(labels.count, 9)) where count < labels.count {
            let site = labels.suffix(count).joined(separator: ".")
            if registrable(site, host) { return site }
        }
        return host
    }

    /// Whether two hosts surely belong to the same owner.
    ///
    /// - Parameters:
    ///   - first: A lowercase host.
    ///   - second: Another lowercase host.
    /// - Returns: False for different numeric addresses and for sites that only share a suffix such as `co.uk`.
    static func sameOwner(_ first: String, _ second: String) -> Bool {
        func isName(_ host: String) -> Bool { !host.contains(":") && host.contains(where: \.isLetter) }
        return first == second || isName(first) && isName(second) && domain(of: first) == domain(of: second)
    }

    /// The strongest signature kind the site accepts.
    ///
    /// An empty list means the web's defaults, which include P-256.
    var algorithm: SavedPasskey.Algorithm? {
        guard let algorithms, !algorithms.isEmpty else { return .classic }
        return [.quantum, .classic].first { algorithms.contains($0.rawValue) }
    }

    /// The exact text both sides sign and check.
    ///
    /// - Parameter origin: The verified page.
    /// - Returns: The client data in the order WebAuthn fixes.
    func clientData(origin: String) -> Data {
        let type = kind == .create ? "webauthn.create" : "webauthn.get"
        return Data(
            #"{"type":"\#(type)","challenge":"\#(challenge.base64URL)","origin":"\#(origin)","crossOrigin":false}"#.utf8
        )
    }
}

/// Builds what a site receives.
nonisolated enum PasskeyAnswer {
    /// The person was there, proved it, and the passkey may later move to another device.
    private static let flags: UInt8 = 0x01 | 0x04 | 0x08

    private static func authenticator(_ site: String, created: Data? = nil) -> Data {
        // Synced and movable passkeys always report a zero counter.
        Data(SHA256.hash(data: Data(site.utf8))) + [flags | (created == nil ? 0 : 0x40), 0, 0, 0, 0]
            + (created ?? Data())
    }

    private static func write(_ values: [String: String?]) -> String {
        let present = values.compactMapValues { $0 }
        return (try? JSONEncoder().encode(present)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    /// Reports a new passkey without attestation, so the site learns nothing about this Mac.
    ///
    /// - Parameters:
    ///   - passkey: The saved passkey.
    ///   - key: Its key.
    ///   - client: The client data.
    /// - Returns: JSON for ``PasskeyBridge``.
    static func created(_ passkey: SavedPasskey, key: PasskeyKey, client: Data) -> String {
        let length = passkey.id.count
        let credential =
            Data(repeating: 0, count: 16) + [UInt8(length >> 8), UInt8(length & 255)] + passkey.id + key.cose
        let data = authenticator(passkey.site, created: credential)
        let object = CBOR.map([
            (CBOR.text("fmt"), CBOR.text("none")), (CBOR.text("attStmt"), CBOR.map([])),
            (CBOR.text("authData"), CBOR.bytes(data)),
        ])
        return write([
            "id": passkey.id.base64URL, "client": client.base64URL, "object": object.base64URL,
            "data": data.base64URL, "key": key.subjectPublicKey?.base64URL,
            "algorithm": String(passkey.algorithm.rawValue),
        ])
    }

    /// Signs a site's challenge.
    ///
    /// - Parameters:
    ///   - passkey: The passkey the person chose.
    ///   - key: Its key.
    ///   - client: The client data.
    /// - Returns: JSON for ``PasskeyBridge``.
    /// - Throws: An error when CryptoKit refuses.
    static func signed(_ passkey: SavedPasskey, key: PasskeyKey, client: Data) throws -> String {
        let data = authenticator(passkey.site)
        let signature = try key.sign(data + Data(SHA256.hash(data: client)))
        return write([
            "id": passkey.id.base64URL, "client": client.base64URL, "data": data.base64URL,
            "signature": signature.base64URL, "user": passkey.user.base64URL,
        ])
    }

    /// Refuses a request.
    ///
    /// - Parameter reason: The web's name for the error.
    /// - Returns: JSON for ``PasskeyBridge``.
    static func refused(_ reason: PasskeyRequest.Refusal) -> String { write(["error": reason.rawValue]) }
}

nonisolated extension Data {
    /// Reads the web's base64 without padding.
    ///
    /// - Parameter text: Base64url text.
    init?(base64URL text: String) {
        let plain = text.replacing("-", with: "+").replacing("_", with: "/")
        self.init(base64Encoded: plain + String(repeating: "=", count: (4 - plain.utf8.count % 4) % 4))
    }

    /// The web's base64 without padding.
    var base64URL: String {
        base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
    }
}
