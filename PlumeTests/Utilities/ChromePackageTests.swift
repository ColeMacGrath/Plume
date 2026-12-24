import CryptoKit
import Foundation
import Security
import Testing

@testable import Plume

/// Builds small packages with throwaway keys, so no test needs the store or a real extension.
struct ChromePackageTests {
    /// The bytes that a package signs unless a test brings its own.
    let archive = Data([0x50, 0x4b, 0x03, 0x04]) + Data("tide pools".utf8)

    /// A throwaway developer or store key.
    struct Signer {
        /// The public key, as a package names it.
        let key: Data
        /// Whether the key is P-256 rather than RSA.
        let elliptic: Bool
        /// Signs a package’s digest.
        let sign: (SHA256.Digest) throws -> Data

        /// Makes a P-256 key.
        ///
        /// - Returns: A signer that exists only in this test.
        static func curve() -> Signer {
            let secret = P256.Signing.PrivateKey()
            return Signer(key: secret.publicKey.derRepresentation, elliptic: true) {
                try secret.signature(for: $0).derRepresentation
            }
        }

        /// Makes an RSA key.
        ///
        /// - Parameter bits: The key’s size.
        /// - Returns: A signer that exists only in this test.
        /// - Throws: When the system can’t make the key.
        static func rsa(_ bits: Int = 2048) throws -> Signer {
            let attributes = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: bits] as CFDictionary
            let created = SecKeyCreateRandomKey(attributes, nil)
            let secret = try #require(created)
            let open = try #require(SecKeyCopyPublicKey(secret))
            let exported = SecKeyCopyExternalRepresentation(open, nil)
            let bare = try #require(exported) as Data
            let algorithm = Data([48, 13, 6, 9, 42, 134, 72, 134, 247, 13, 1, 1, 1, 5, 0])
            let wrapped = element(48, algorithm + element(3, Data([0]) + bare))
            return Signer(key: wrapped, elliptic: false) { digest in
                let result = SecKeyCreateSignature(
                    secret, .rsaSignatureDigestPKCS1v15SHA256, Data(digest) as CFData, nil)
                return try #require(result) as Data
            }
        }

        private static func element(_ tag: UInt8, _ data: Data) -> Data {
            Data([tag, 130, UInt8(data.count >> 8), UInt8(data.count & 255)]) + data
        }
    }

    private func little(_ value: Int) -> Data {
        Data((0..<4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) })
    }

    private func field(_ number: Int, _ data: Data) -> Data {
        func variable(_ value: Int) -> Data {
            var value = value
            var bytes = Data()
            while value > 127 {
                bytes.append(UInt8(value & 127) | 128)
                value >>= 7
            }
            return bytes + [UInt8(value)]
        }
        return variable(number << 3 | 2) + variable(data.count) + data
    }

    /// The digest that names a key.
    ///
    /// - Parameter signer: The key’s owner.
    /// - Returns: SHA-256 of the public key.
    func hash(_ signer: Signer) -> Data { Data(SHA256.hash(data: signer.key)) }

    /// The identifier that belongs to a developer’s key.
    ///
    /// - Parameter signer: The developer.
    /// - Returns: 32 letters from a to p.
    func id(_ signer: Signer) -> String {
        String(decoding: hash(signer).prefix(16).flatMap { [97 + ($0 >> 4), 97 + ($0 & 15)] }, as: UTF8.self)
    }

    /// Writes a package.
    ///
    /// - Parameters:
    ///   - owner: The developer whose key names it.
    ///   - signers: Everyone who signs it.
    ///   - extra: More header bytes.
    ///   - version: The claimed format.
    ///   - content: The archive, or nil for a fixture that isn’t a complete one.
    /// - Returns: The whole file.
    /// - Throws: When a signature can’t be made.
    func package(
        _ owner: Signer, _ signers: [Signer], extra: Data = Data(), version: Int = 3, content: Data? = nil
    ) throws -> Data {
        let archive = content ?? archive
        let signed = field(1, hash(owner).prefix(16))
        var digest = SHA256()
        digest.update(data: Data("CRX3 SignedData\0".utf8) + little(signed.count) + signed + archive)
        let value = digest.finalize()
        var header = Data()
        for signer in signers {
            header += field(signer.elliptic ? 3 : 2, field(1, signer.key) + field(2, try signer.sign(value)))
        }
        header += field(10000, signed) + extra
        return Data("Cr24".utf8) + little(version) + little(header.count) + header + archive
    }

    @Test func `A package signed by its developer and the store opens`() throws {
        let store = Signer.curve()
        // Long-lived extensions such as Vimium still have 1024-bit developer keys.
        for owner in [try Signer.rsa(), try Signer.rsa(1024), Signer.curve()] {
            let data = try package(owner, [owner, store])
            let result = try ChromePackage(data, expected: id(owner), publisher: hash(store))
            #expect(result.id == id(owner))
            #expect(result.key == owner.key)
            #expect(result.archive == archive)
            // The real store never signed this fixture.
            #expect(throws: ChromePackage.Failure.unpublished) { try ChromePackage(data, expected: id(owner)) }
        }
    }

    @Test func `Copied, changed and unsigned packages are refused`() throws {
        let store = Signer.curve()
        let owner = try Signer.rsa()
        let other = Signer.curve()
        let publisher = hash(store)
        let good = try package(owner, [owner, store])
        #expect(throws: ChromePackage.Failure.unpublished) {
            try ChromePackage(try package(owner, [owner]), expected: id(owner), publisher: publisher)
        }
        #expect(throws: ChromePackage.Failure.mismatch) {
            try ChromePackage(good, expected: id(other), publisher: publisher)
        }
        // The store’s signature alone doesn’t prove which developer owns the identifier.
        #expect(throws: ChromePackage.Failure.mismatch) {
            try ChromePackage(try package(owner, [other, store]), expected: id(owner), publisher: publisher)
        }
        var changed = good
        changed[changed.endIndex - 1] ^= 1
        #expect(throws: ChromePackage.Failure.signature) {
            try ChromePackage(changed, expected: id(owner), publisher: publisher)
        }
        #expect(throws: ChromePackage.Failure.signature) {
            try ChromePackage(good + Data([0]), expected: id(owner), publisher: publisher)
        }
        // One extra broken signature spoils an otherwise valid package.
        let broken = Signer(key: other.key, elliptic: true) { _ in try other.sign(SHA256.hash(data: Data())) }
        #expect(throws: ChromePackage.Failure.signature) {
            try ChromePackage(try package(owner, [owner, store, broken]), expected: id(owner), publisher: publisher)
        }
    }

    @Test func `Truncated, ambiguous and oversized packages are refused`() throws {
        let store = Signer.curve()
        let owner = Signer.curve()
        let publisher = hash(store)
        let good = try package(owner, [owner, store])
        let marker = field(9, Data([0x50, 0x4b, 0x05, 0x06]))
        let repeated = field(10000, field(1, hash(store).prefix(16)))
        var cases = [
            Data(), Data("Cr24".utf8), Data(repeating: 0, count: 64),
            try package(owner, [owner, store], version: 2),
            try package(owner, [owner, store], extra: marker),
            try package(owner, [owner, store], extra: repeated),
            Data("Cr24".utf8) + little(3) + little(1 << 30) + good.dropFirst(12),
        ]
        cases += [13, 40, good.count - archive.count].map { Data(good.prefix($0)) }
        for data in cases {
            #expect(throws: ChromePackage.Failure.malformed) {
                try ChromePackage(data, expected: id(owner), publisher: publisher)
            }
        }
        for name in ["", id(owner).uppercased(), String(repeating: "q", count: 32), id(owner) + "a"] {
            #expect(!ChromePackage.isIdentifier(name))
            #expect(throws: ChromePackage.Failure.malformed) {
                try ChromePackage(good, expected: name, publisher: publisher)
            }
        }
    }
}
