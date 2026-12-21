import CryptoKit
import Foundation

/// Two independent verification keys sealed inside a distributed Plume app.
nonisolated struct UpdateKeys: Codable {
    /// Ed25519 public key bytes.
    let ed25519: Data
    /// ML-DSA-65 public key bytes.
    let mlDSA65: Data

    /// Reads the publisher’s public verification keys from the host app.
    ///
    /// - Parameter app: The installed Plume bundle.
    /// - Throws: A read or decoding error for an unconfigured bundle.
    init(app: URL) throws {
        let source = app.appending(path: "Contents/Resources/UpdateKeys.json")
        self = try JSONDecoder().decode(Self.self, from: Data(contentsOf: source))
        _ = try Curve25519.Signing.PublicKey(rawRepresentation: ed25519)
        _ = try MLDSA65.PublicKey(rawRepresentation: mlDSA65)
    }

    /// Pairs raw public keys for signing checks and disposable tests.
    init(ed25519: Data, mlDSA65: Data) {
        self.ed25519 = ed25519
        self.mlDSA65 = mlDSA65
    }
}

/// Signed metadata for exactly one stable Apple silicon release.
nonisolated struct UpdateManifest: Codable, Equatable {
    /// Domain separator for this app, platform and feed format.
    let product: String
    /// Strictly increasing bundle version.
    let build: Int
    /// Exact compressed length.
    let bytes: Int
    /// SHA-256 of the final, stapled app archive.
    let digest: Data
    /// Full SHA-256 Git object ID of the Plume source revision.
    let revision: String
    /// Signed display version, absent in early feeds.
    ///
    /// Build remains the only ordering key.
    var version: String?

    /// Optional, reviewed CEF decisions covered by both existing signatures.
    ///
    /// Missing entries have no effect on a previously confirmed warning.
    var chromium: [String: Bool]?

    /// Accepts only exact prebuilt versions.
    ///
    /// The server cannot supply display text or links.
    var validAdvisory: Bool {
        guard let chromium else { return true }
        return (1...24).contains(chromium.count)
            && chromium.keys.allSatisfy { version in
                version.utf8.count <= 128
                    && version.wholeMatch(of: /[0-9]+\.[0-9]+\.[0-9]+\+g[0-9a-f]{7,12}\+chromium-[0-9]+(\.[0-9]+){3}/)
                        != nil
            }
    }

    private var validVersion: Bool {
        guard let version else { return true }
        let components = version.split(separator: ".", omittingEmptySubsequences: false)
        return components.count == 3
            && components.allSatisfy {
                !$0.isEmpty && ($0 == "0" || $0.first != "0") && $0.allSatisfy { $0.isASCII && $0.isNumber }
            }
    }

    /// GitHub transports the exact signed bytes without reserializing the payload.
    struct Envelope: Codable {
        /// Encoded release metadata.
        let payload: Data
        /// Classical signature over the payload.
        let ed25519: Data
        /// Post-quantum signature over the same payload.
        let mlDSA65: Data
    }

    /// Verifies both signatures before interpreting any release field.
    ///
    /// - Parameters:
    ///   - data: Bounded feed response.
    ///   - keys: Public keys from the installed app.
    ///   - current: Build currently installed.
    /// - Returns: A strictly newer release or nil for malformed, stale or unauthenticated data.
    static func verified(_ data: Data, keys: UpdateKeys, current: Int) -> Self? {
        guard current > 0, let release = authenticated(data, keys: keys), release.build > current else { return nil }
        return release
    }

    /// Validates a feed for display.
    ///
    /// Only the installer’s strict newer-build check permits exchange.
    ///
    /// - Returns: Authentic release details, including the installed build, or nil on any validation failure.
    static func authenticated(_ data: Data, keys: UpdateKeys) -> Self? {
        guard data.count <= 16384,
            let envelope = try? JSONDecoder().decode(Envelope.self, from: data),
            let classical = try? Curve25519.Signing.PublicKey(rawRepresentation: keys.ed25519),
            let quantum = try? MLDSA65.PublicKey(rawRepresentation: keys.mlDSA65),
            classical.isValidSignature(envelope.ed25519, for: envelope.payload),
            quantum.isValidSignature(envelope.mlDSA65, for: envelope.payload),
            let value = try? JSONDecoder().decode(Self.self, from: envelope.payload),
            value.product == "Plume-macOS-arm64-stable-v1", value.build > 0, value.validVersion, value.validAdvisory,
            (1...536870912).contains(value.bytes), value.digest.count == 32,
            value.revision.utf8.count == 64,
            value.revision.allSatisfy({ $0.isASCII && $0.isHexDigit && !$0.isUppercase })
        else { return nil }
        return value
    }

    /// Writes only payload bytes into a new file in the installer’s private directory.
    ///
    /// Copying the download’s sandbox metadata can prevent macOS from opening the extracted app.
    /// The caller discards the entire directory on any failure.
    /// - Parameters:
    ///   - source: The untrusted browser download.
    ///   - copy: A fresh installer-owned destination.
    /// - Returns: Whether the staged file matches the signed size and digest.
    /// - Throws: File errors, including an existing destination, or cancellation.
    func stage(_ source: URL, at copy: URL) throws -> Bool {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        try Data().write(to: copy, options: .withoutOverwriting)
        let output = try FileHandle(forWritingTo: copy)
        defer { try? output.close() }
        var remaining = bytes
        while let block = try autoreleasepool(invoking: { try input.read(upToCount: 1 << 20) }), !block.isEmpty {
            try Task.checkCancellation()
            guard block.count <= remaining else { return false }
            try output.write(contentsOf: block)
            remaining -= block.count
        }
        try output.close()
        return try remaining == 0 && matches(copy)
    }

    /// Checks a private file copy in bounded chunks before extraction.
    ///
    /// - Parameter archive: Local archive to verify without following a feed-provided path.
    /// - Returns: Whether length and digest both match.
    /// - Throws: A read error or task cancellation.
    func matches(_ archive: URL) throws -> Bool {
        let file = try FileHandle(forReadingFrom: archive)
        defer { try? file.close() }
        var hash = SHA256()
        var count = 0
        while let block = try autoreleasepool(invoking: { try file.read(upToCount: 1 << 20) }), !block.isEmpty {
            try Task.checkCancellation()
            count += block.count
            guard count <= bytes else { return false }
            hash.update(data: block)
        }
        return count == bytes && Data(hash.finalize()) == digest
    }

    /// The account home outside the sandbox container, for matching the per-user Applications folder.
    static var home: URL {
        // Copy the system account path immediately. No pointer crosses an isolation boundary.
        guard let entry = unsafe getpwuid(getuid()), let path = unsafe entry.pointee.pw_dir else {
            return URL(filePath: "/var/empty")
        }
        return unsafe URL(filePath: String(cString: path))
    }

    /// Accepts only the two conventional installation locations, excluding aliases and translocation.
    static func installed(_ app: URL, home: URL) -> Bool {
        let path = app.path
        return (path == "/Applications/Plume.app" || path == home.appending(path: "Applications/Plume.app").path)
            && app.resolvingSymlinksInPath().path == path
    }
}
