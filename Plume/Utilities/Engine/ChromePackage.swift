import CryptoKit
import Foundation
import Security

/// A Chrome Web Store package whose signatures were checked before anything inside it is read.
///
/// The layout and rules follow Chromium’s `crx_verifier.cc`. Every signature must be valid, one must come from
/// the developer key that gives the extension its identifier, and one must come from the store itself.
nonisolated struct ChromePackage: Sendable {
    /// The reason a package was refused, without any of its contents.
    enum Failure: Error {
        /// Not a complete version 3 package within Plume’s limits.
        case malformed
        /// Signed by its developer but not by the store.
        case unpublished
        /// Belongs to a different extension than the one requested.
        case mismatch
        /// At least one signature doesn’t cover these exact bytes.
        case signature
    }

    /// The extension’s store identifier, 32 letters from a to p.
    let id: String
    /// The developer’s public key, which keeps the store identifier once the files are unpacked.
    let key: Data
    /// The ZIP archive that the signatures cover.
    let archive: Data

    /// The largest package Plume reads.
    static let limit = 128 << 20
    /// SHA-256 of the public key the Chrome Web Store signs every package with.
    static let store = Data([
        0x61, 0xf7, 0xf2, 0xa6, 0xbf, 0xcf, 0x74, 0xcd, 0x0b, 0xc1, 0xfe, 0x24, 0x97, 0xcc, 0x9b, 0x04,
        0x25, 0x4c, 0x65, 0x8f, 0x79, 0xf2, 0x14, 0x53, 0x92, 0x86, 0x7e, 0xa8, 0x36, 0x63, 0x67, 0xcf,
    ])

    /// Checks a whole package.
    ///
    /// Call it off the main actor, because it hashes every byte.
    ///
    /// - Parameters:
    ///   - data: Untrusted bytes from the network.
    ///   - expected: The identifier the person chose in the store.
    ///   - publisher: The required store key. Tests supply their own.
    /// - Throws: ``Failure`` for anything other than a package the store signed for this extension.
    init(_ data: Data, expected: String, publisher: Data = Self.store) throws {
        guard Self.isIdentifier(expected), (16...Self.limit).contains(data.count) else { throw Failure.malformed }
        var file = Reader(data)
        guard try file.take(4) == Data("Cr24".utf8), try file.number() == 3 else { throw Failure.malformed }
        let size = try file.number()
        guard (1...Self.headerLimit).contains(size) else { throw Failure.malformed }
        let header = try file.take(size)
        let archive = file.rest
        // A ZIP marker in the header could make another reader open different files than the signed ones.
        guard archive.starts(with: [0x50, 0x4b, 0x03, 0x04]),
            !Self.markers.contains(where: { header.firstRange(of: $0) != nil })
        else { throw Failure.malformed }

        var proofs: [Proof] = []
        var signed: Data?
        for field in try Reader.fields(header) {
            switch field.number {
            case 2, 3:
                guard proofs.count < 8 else { throw Failure.malformed }
                proofs.append(try Proof(field.value, elliptic: field.number == 3))
            case 10000:
                guard signed == nil else { throw Failure.malformed }
                signed = field.value
            default:
                break
            }
        }
        guard let signed else { throw Failure.malformed }
        let names = try Reader.fields(signed).filter { $0.number == 1 }
        guard names.count == 1, let name = names.first?.value, name.count == 16 else { throw Failure.malformed }
        let id = Self.identifier(name)
        guard id == expected, let owner = proofs.first(where: { Data(SHA256.hash(data: $0.key)).prefix(16) == name })
        else { throw Failure.mismatch }
        guard proofs.contains(where: { Data(SHA256.hash(data: $0.key)) == publisher }) else {
            throw Failure.unpublished
        }

        var hash = SHA256()
        hash.update(data: Data("CRX3 SignedData\0".utf8))
        hash.update(data: withUnsafeBytes(of: UInt32(signed.count).littleEndian) { unsafe Data($0) })
        hash.update(data: signed)
        hash.update(data: archive)
        let digest = hash.finalize()
        guard proofs.allSatisfy({ $0.covers(digest) }) else { throw Failure.signature }
        self.id = id
        key = owner.key
        self.archive = archive
    }

    /// Whether text has the exact form of a store identifier.
    ///
    /// - Parameter text: Untrusted text, such as the end of a store address.
    /// - Returns: True only for 32 letters from a to p.
    static func isIdentifier(_ text: String) -> Bool {
        text.utf8.count == 32 && text.utf8.allSatisfy { (97...112).contains($0) }
    }

    private static let headerLimit = 1 << 20
    private static let markers = [
        Data([0x50, 0x4b, 0x05, 0x06]), Data([0x50, 0x4b, 0x06, 0x07]), Data([0x50, 0x4b, 0x06, 0x06]),
    ]

    // Chromium writes each half byte as a letter from a to p.
    private static func identifier(_ bytes: Data) -> String {
        String(decoding: bytes.flatMap { [97 + ($0 >> 4), 97 + ($0 & 15)] }, as: UTF8.self)
    }

    /// One public key and its signature over the package.
    private struct Proof {
        let key: Data
        let signature: Data
        let elliptic: Bool

        init(_ data: Data, elliptic: Bool) throws {
            let fields = try Reader.fields(data)
            let keys = fields.filter { $0.number == 1 }
            let signatures = fields.filter { $0.number == 2 }
            guard keys.count == 1, signatures.count == 1, let key = keys.first?.value,
                let signature = signatures.first?.value, (1...4096).contains(key.count),
                (1...4096).contains(signature.count)
            else { throw Failure.malformed }
            self.key = key
            self.signature = signature
            self.elliptic = elliptic
        }

        func covers(_ digest: SHA256.Digest) -> Bool {
            if elliptic {
                guard let key = try? P256.Signing.PublicKey(derRepresentation: key),
                    let signature = try? P256.Signing.ECDSASignature(derRepresentation: signature)
                else { return false }
                return key.isValidSignature(signature, for: digest)
            }
            guard let bare = Self.rsa(key) else { return false }
            let attributes =
                [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic] as CFDictionary
            guard let key = SecKeyCreateWithData(bare as CFData, attributes, nil),
                // Extensions published before 2012 keep 1024-bit keys, which Chromium accepts too. The store’s
                // own P-256 signature, which every package needs, doesn’t rely on them.
                SecKeyGetBlockSize(key) >= 128
            else { return false }
            return SecKeyVerifySignature(
                key, .rsaSignatureDigestPKCS1v15SHA256, Data(digest) as CFData, signature as CFData, nil)
        }

        // Security takes the bare RSA key, while the package wraps it with its algorithm.
        private static func rsa(_ wrapped: Data) -> Data? {
            let algorithm = Data([
                0x30, 0x0d, 0x06, 0x09, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x01, 0x05, 0x00,
            ])
            var outer = Reader(wrapped)
            guard let content = try? outer.element(0x30), outer.rest.isEmpty else { return nil }
            var inner = Reader(content)
            guard (try? inner.take(algorithm.count)) == algorithm, let bits = try? inner.element(0x03),
                inner.rest.isEmpty, bits.first == 0
            else { return nil }
            return Data(bits.dropFirst())
        }
    }

    /// Reads untrusted bytes in order and fails instead of passing the end.
    private struct Reader {
        private(set) var rest: Data

        init(_ data: Data) { rest = data }

        mutating func take(_ count: Int) throws -> Data {
            guard count >= 0, count <= rest.count else { throw Failure.malformed }
            defer { rest = rest.dropFirst(count) }
            return Data(rest.prefix(count))
        }

        mutating func number() throws -> Int {
            try take(4).reversed().reduce(0) { $0 << 8 | Int($1) }
        }

        mutating func variable() throws -> UInt64 {
            var value: UInt64 = 0
            for shift in stride(from: UInt64(0), to: 63, by: 7) {
                guard let byte = try take(1).first else { throw Failure.malformed }
                value |= UInt64(byte & 127) << shift
                if byte < 128 { return value }
            }
            throw Failure.malformed
        }

        /// One DER value with the given tag.
        mutating func element(_ tag: UInt8) throws -> Data {
            guard try take(1).first == tag, let first = try take(1).first else { throw Failure.malformed }
            guard first >= 128 else { return try take(Int(first)) }
            guard (129...130).contains(first) else { throw Failure.malformed }
            return try take(try take(Int(first) - 128).reduce(0) { $0 << 8 | Int($1) })
        }

        /// The length-delimited fields of one protocol buffer message.
        ///
        /// Other kinds are skipped.
        static func fields(_ data: Data) throws -> [(number: UInt64, value: Data)] {
            var reader = Reader(data)
            var found: [(number: UInt64, value: Data)] = []
            while !reader.rest.isEmpty {
                let tag = try reader.variable()
                switch tag & 7 {
                case 0: _ = try reader.variable()
                case 1: _ = try reader.take(8)
                case 2:
                    guard let count = Int(exactly: try reader.variable()), found.count < 64 else {
                        throw Failure.malformed
                    }
                    found.append((tag >> 3, try reader.take(count)))
                case 5: _ = try reader.take(4)
                default: throw Failure.malformed
                }
            }
            return found
        }
    }
}
