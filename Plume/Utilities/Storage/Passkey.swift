import CryptoKit
import Foundation

/// A passkey Plume keeps for one site, without its private key.
nonisolated struct SavedPasskey: Identifiable, Equatable, Codable, Sendable {
    /// The signature a site agreed to.
    enum Algorithm: Int, Codable, Sendable {
        /// ML-DSA-65, which resists attacks by quantum computers.
        case quantum = -49
        /// ECDSA with P-256 and SHA-256, which nearly every site accepts.
        case classic = -7
    }

    /// The random credential identifier the site stores.
    let id: Data
    /// The domain that owns the passkey.
    let site: String
    /// The site's own identifier for the account.
    let user: Data
    /// The account's name on the site.
    let name: String
    /// The signature the site agreed to.
    let algorithm: Algorithm
}

/// The private key of a passkey, in memory only while it is created or used.
nonisolated enum PasskeyKey {
    /// Signs with ML-DSA-65.
    case quantum(MLDSA65.PrivateKey)
    /// Signs with P-256.
    case classic(P256.Signing.PrivateKey)

    /// Creates a random key.
    ///
    /// - Parameter algorithm: The signature the site accepts.
    /// - Throws: An error when CryptoKit can't create the key.
    init(_ algorithm: SavedPasskey.Algorithm) throws {
        switch algorithm {
        case .quantum: self = .quantum(try MLDSA65.PrivateKey())
        case .classic: self = .classic(P256.Signing.PrivateKey())
        }
    }

    /// Opens a key that ``LoginFile`` unsealed.
    ///
    /// - Parameters:
    ///   - bytes: The representation from ``representation``.
    ///   - algorithm: The saved signature kind.
    /// - Throws: An error for bytes that aren't a key of this kind.
    init(_ bytes: Data, algorithm: SavedPasskey.Algorithm) throws {
        switch algorithm {
        case .quantum: self = .quantum(try MLDSA65.PrivateKey(integrityCheckedRepresentation: bytes))
        case .classic: self = .classic(try P256.Signing.PrivateKey(rawRepresentation: bytes))
        }
    }

    /// The bytes to seal.
    var representation: Data {
        switch self {
        case .quantum(let key): key.integrityCheckedRepresentation
        case .classic(let key): key.rawRepresentation
        }
    }

    /// The public key as a COSE map with its keys in the canonical order.
    var cose: Data {
        switch self {
        case .quantum(let key):
            // RFC 9964: kty 7 is an algorithm key pair, and pub is label -1.
            return CBOR.map([
                (CBOR.integer(1), CBOR.integer(7)), (CBOR.integer(3), CBOR.integer(-49)),
                (CBOR.integer(-1), CBOR.bytes(key.publicKey.rawRepresentation)),
            ])
        case .classic(let key):
            let point = key.publicKey.rawRepresentation
            return CBOR.map([
                (CBOR.integer(1), CBOR.integer(2)), (CBOR.integer(3), CBOR.integer(-7)),
                (CBOR.integer(-1), CBOR.integer(1)), (CBOR.integer(-2), CBOR.bytes(point.prefix(32))),
                (CBOR.integer(-3), CBOR.bytes(point.suffix(32))),
            ])
        }
    }

    /// The public key in the form scripts can import, or nil for a kind browsers can't import yet.
    var subjectPublicKey: Data? {
        if case .classic(let key) = self { key.publicKey.derRepresentation } else { nil }
    }

    /// Signs a site's challenge.
    ///
    /// - Parameter message: The authenticator data followed by the digest of the client data.
    /// - Returns: The signature in the encoding WebAuthn expects.
    /// - Throws: An error when CryptoKit refuses.
    func sign(_ message: Data) throws -> Data {
        switch self {
        case .quantum(let key): try key.signature(for: message)
        case .classic(let key): try key.signature(for: message).derRepresentation
        }
    }
}

/// The few CBOR forms a passkey needs.
///
/// Nothing here reads CBOR.
nonisolated enum CBOR {
    private static func head(_ kind: UInt8, _ value: Int) -> Data {
        let kind = kind << 5
        switch value {
        case ..<24: return Data([kind | UInt8(value)])
        case ..<256: return Data([kind | 24, UInt8(value)])
        case ..<65536: return Data([kind | 25, UInt8(value >> 8), UInt8(value & 255)])
        case ..<(1 << 32): return Data([kind | 26] + (0..<4).map { UInt8(truncatingIfNeeded: value >> (24 - $0 * 8)) })
        default: return Data([kind | 27] + (0..<8).map { UInt8(truncatingIfNeeded: value >> (56 - $0 * 8)) })
        }
    }

    /// Encodes an integer.
    ///
    /// - Parameter value: Any number.
    /// - Returns: The shortest encoding.
    static func integer(_ value: Int) -> Data { value < 0 ? head(1, -1 - value) : head(0, value) }

    /// Encodes bytes.
    ///
    /// - Parameter value: The bytes.
    /// - Returns: A length followed by the bytes.
    static func bytes(_ value: Data) -> Data { head(2, value.count) + value }

    /// Encodes text.
    ///
    /// - Parameter value: The text.
    /// - Returns: A length followed by UTF-8.
    static func text(_ value: String) -> Data { head(3, value.utf8.count) + Data(value.utf8) }

    /// Encodes a map in the order given.
    ///
    /// - Parameter pairs: Encoded keys and values, already in canonical order.
    /// - Returns: The encoded map.
    static func map(_ pairs: [(Data, Data)]) -> Data { pairs.reduce(head(5, pairs.count)) { $0 + $1.0 + $1.1 } }
}
