import CryptoKit
import Foundation

/// Two independent verification keys sealed inside a distributed Plume app.
nonisolated struct UpdateKeys: Codable, Equatable {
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

    fileprivate func sign(_ payload: Data, _ classical: Data, _ quantum: Data) -> Bool {
        guard let first = try? Curve25519.Signing.PublicKey(rawRepresentation: ed25519),
            let second = try? MLDSA65.PublicKey(rawRepresentation: mlDSA65)
        else { return false }
        return first.isValidSignature(classical, for: payload) && second.isValidSignature(quantum, for: payload)
    }

    fileprivate var valid: Bool {
        (try? Curve25519.Signing.PublicKey(rawRepresentation: ed25519)) != nil
            && (try? MLDSA65.PublicKey(rawRepresentation: mlDSA65)) != nil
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
    /// Signed version of Plume itself, always three numbers and absent in early feeds.
    ///
    /// Build remains the only ordering key. Apple’s version field takes no fourth number. About can show a feed without
    /// it, but the installer never uses one.
    var version: String?
    /// The same version with a fourth number that counts Chromium updates, absent in feeds before it existed.
    ///
    /// Only for display. The installer compares ``version``.
    var release: String?

    /// A short-lived request to open this exact build after installation.
    ///
    /// It never authorizes an installation.
    nonisolated struct Restart: Codable {
        /// Build covered by the release signatures.
        let build: Int
        /// Signed digest of the requested archive.
        let digest: Data
        /// Time of the final quit decision.
        let created: Date

        /// Checks the request against the replacement.
        ///
        /// - Parameters:
        ///   - update: The independently verified release.
        ///   - now: Time at which the helper reads the request.
        /// - Returns: True only for the requested archive within one minute of the decision.
        func matches(_ update: UpdateManifest, at now: Date) -> Bool {
            build == update.build && digest == update.digest && (0...60).contains(now.timeIntervalSince(created))
        }
    }

    /// Optional, reviewed CEF decisions covered by both existing signatures.
    ///
    /// Missing entries have no effect on a previously confirmed warning.
    var chromium: [String: Bool]?

    /// When the publisher signed this feed, in seconds since 1970, absent in early feeds.
    var issued: Int?
    /// When the feed stops showing that nothing newer exists, in seconds since 1970.
    var expires: Int?
    /// The oldest build without a serious security problem known to the publisher.
    var secureBuild: Int?
    /// The latest security release of each macOS the publisher follows, by its first number.
    var systems: [String: String]?
    /// The keys inside this release when the publisher replaces the current ones, which sign this choice.
    var nextKeys: UpdateKeys?

    /// Whether this feed may take the place of the last one accepted.
    ///
    /// - Parameter previous: The stored feed, or nil when there is none.
    /// - Returns: False for an older build, and for a changed statement about the same build.
    func follows(_ previous: Self?) -> Bool {
        guard let previous else { return true }
        return build > previous.build || self == previous
    }

    /// Whether a build has a serious security problem that this release corrects.
    ///
    /// - Parameter current: The running build.
    /// - Returns: True below the oldest build the publisher considers safe.
    func critical(for current: Int) -> Bool { secureBuild.map { current < $0 } == true }

    /// Whether the feed is too old to show that nothing newer exists.
    ///
    /// - Parameter date: The current time.
    /// - Returns: False for early feeds, which carry no date.
    func expired(at date: Date) -> Bool { expires.map { date.timeIntervalSince1970 >= Double($0) } == true }

    /// Finds a security release that this Mac lacks.
    ///
    /// - Parameter system: The running macOS.
    /// - Returns: The version to install, or nil when it is there already or the publisher doesn’t follow this macOS.
    func missingSystem(_ system: OperatingSystemVersion) -> String? {
        guard let version = systems?[String(system.majorVersion)] else { return nil }
        let parts = version.split(separator: ".").compactMap { Int($0) }
        let running = [system.majorVersion, system.minorVersion, system.patchVersion]
        return running.lexicographicallyPrecedes(parts) ? version : nil
    }

    /// Whether an app with these keys may replace one with the current keys.
    ///
    /// - Parameters:
    ///   - incoming: The keys inside the new app.
    ///   - current: The keys of the installed app, which signed this feed.
    /// - Returns: True for the same keys, or for new ones named here.
    func accepts(_ incoming: UpdateKeys, from current: UpdateKeys) -> Bool {
        incoming == current || incoming == nextKeys
    }

    private var validNotices: Bool {
        if issued != nil || expires != nil {
            // A year is far more than a feed ever needs.
            guard let issued, let expires, issued > 0, expires > issued, expires - issued <= 366 * 86400 else {
                return false
            }
        }
        if let secureBuild, !(1...build).contains(secureBuild) { return false }
        if let nextKeys, !nextKeys.valid { return false }
        guard let systems else { return true }
        return (1...8).contains(systems.count)
            && systems.allSatisfy { major, version in
                // The lookup uses only the first number, so a longer name would never be found.
                major.wholeMatch(of: /[1-9][0-9]+/) != nil && version.utf8.count <= 16
                    && version.hasPrefix(major + ".")
                    && version.wholeMatch(of: /[1-9][0-9]+(\.[0-9]+){1,2}/) != nil
            }
    }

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
        guard let version else { return release == nil }
        guard Self.numbers(version, count: 3) else { return false }
        guard let release else { return true }
        return release.hasPrefix(version + ".") && Self.numbers(release, count: 4)
    }

    private static func numbers(_ text: String, count: Int) -> Bool {
        let components = text.split(separator: ".", omittingEmptySubsequences: false)
        return components.count == count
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
        /// Both signatures with replacement keys, while copies with either set of keys are in use.
        var next: Signatures?

        /// Two signatures over one payload.
        struct Signatures: Codable {
            /// Classical signature over the payload.
            let ed25519: Data
            /// Post-quantum signature over the same payload.
            let mlDSA65: Data
        }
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
            keys.sign(envelope.payload, envelope.ed25519, envelope.mlDSA65)
                || envelope.next.map({ keys.sign(envelope.payload, $0.ed25519, $0.mlDSA65) }) == true,
            let value = try? JSONDecoder().decode(Self.self, from: envelope.payload),
            value.product == "Plume-macOS-arm64-stable-v1", value.build > 0, value.validVersion, value.validAdvisory,
            value.validNotices,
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
    ///   - input: The untrusted browser download, opened once so no other file can take its place.
    ///   - copy: A fresh installer-owned destination.
    /// - Returns: Whether the staged file matches the signed size and digest.
    /// - Throws: File errors, including an existing destination, or cancellation.
    func stage(_ input: FileHandle, at copy: URL) throws -> Bool {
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
