import CryptoKit
import Foundation
import Testing

@testable import Plume

/// Exercises the production release verifier with disposable signing keys and no network.
struct UpdateTests {
    @Test func bothSignaturesAndArchiveMustMatch() throws {
        let classical = Curve25519.Signing.PrivateKey()
        let quantum = try MLDSA65.PrivateKey()
        let keys = UpdateKeys(
            ed25519: classical.publicKey.rawRepresentation, mlDSA65: quantum.publicKey.rawRepresentation)
        let bytes = Data("offline".utf8)
        let release = UpdateManifest(
            product: "Plume-macOS-arm64-stable-v1", build: 42,
            bytes: bytes.count, digest: Data(SHA256.hash(data: bytes)), revision: String(repeating: "a", count: 64))
        let payload = try JSONEncoder().encode(release)
        let ed = try classical.signature(for: payload)
        let ml = try quantum.signature(for: payload)
        func verify(_ a: Data, _ b: Data, _ body: Data, current: Int = 41) throws -> UpdateManifest? {
            let envelope = UpdateManifest.Envelope(payload: body, ed25519: a, mlDSA65: b)
            return UpdateManifest.verified(try JSONEncoder().encode(envelope), keys: keys, current: current)
        }
        #expect(try verify(ed, ml, payload) == release)
        let signed = try JSONEncoder().encode(UpdateManifest.Envelope(payload: payload, ed25519: ed, mlDSA65: ml))
        #expect(UpdateManifest.authenticated(signed, keys: keys) == release)
        for version in ["0.1.1000", "1.0", "1..0", "1.2.3 extra", "01.2.3", "1.2.٣"] {
            var candidate = release
            candidate.version = version
            let body = try JSONEncoder().encode(candidate)
            let verified = try verify(classical.signature(for: body), quantum.signature(for: body), body)
            #expect(verified == (version == "0.1.1000" ? candidate : nil))
            #expect(try verify(ed, ml, body) == nil)
        }
        for (version, name) in [
            ("0.0.1", "0.0.1.0"), ("0.0.1", "0.0.1.1000"), ("0.0.1", "0.0.1"), ("0.0.1", "0.0.2.1"),
            ("0.0.1", "0.0.10.1"), ("0.0.1", "0.0.1.01"), ("0.0.1", "0.0.1.1.1"), ("0.0.1", "0.0.1."),
            ("0.0.1", "0.0.1.1 extra"), ("0.0.1", "0.0.1.٣"), ("0.0.1.1", "0.0.1.1"), (nil, "0.0.1.1"),
        ] {
            var candidate = release
            candidate.version = version
            candidate.release = name
            let body = try JSONEncoder().encode(candidate)
            let verified = try verify(classical.signature(for: body), quantum.signature(for: body), body)
            #expect(verified == (["0.0.1.0", "0.0.1.1000"].contains(name) ? candidate : nil), "\(name)")
        }
        for invalid in [
            String(repeating: "a", count: 40), String(repeating: "x", count: 64),
            release.revision.uppercased(), release.revision + "0",
        ] {
            let wrongRevision = UpdateManifest(
                product: release.product, build: release.build, bytes: bytes.count,
                digest: release.digest, revision: invalid)
            let body = try JSONEncoder().encode(wrongRevision)
            let signed = try verify(classical.signature(for: body), quantum.signature(for: body), body)
            #expect(signed == nil)
        }
        #expect(try verify(ed, ml, payload, current: 42) == nil)
        #expect(try verify(ed, ml, payload, current: 43) == nil)
        #expect(try verify(Data(), ml, payload) == nil)
        #expect(try verify(ed, Data(), payload) == nil)
        #expect(try verify(ed, ml, payload + Data([32])) == nil)
        #expect(UpdateManifest.verified(Data(repeating: 0, count: 16385), keys: keys, current: 1) == nil)
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try bytes.write(to: url)
        #expect(try release.matches(url))
        try Data("changed".utf8).write(to: url)
        #expect(try !release.matches(url))
        try (bytes + bytes).write(to: url)
        #expect(try !release.matches(url))
    }

    @Test func stagingRequiresExactBytesAndANewFile() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appending(path: "download")
        let copy = folder.appending(path: "payload")
        let data = Data(repeating: 7, count: (1 << 20) + 1)
        let release = UpdateManifest(
            product: "Plume-macOS-arm64-stable-v1", build: 42, bytes: data.count,
            digest: Data(SHA256.hash(data: data)), revision: String(repeating: "a", count: 64))
        try data.write(to: source)
        #expect(try release.stage(FileHandle(forReadingFrom: source), at: copy))
        try Data([0]).write(to: source)
        #expect(throws: (any Error).self) { try release.stage(FileHandle(forReadingFrom: source), at: copy) }
        #expect(try release.matches(copy))
        for invalid in [data.dropLast(), data + Data([0]), Data(repeating: 3, count: data.count)] {
            try FileManager.default.removeItem(at: copy)
            try invalid.write(to: source)
            #expect(try !release.stage(FileHandle(forReadingFrom: source), at: copy))
        }
    }

    /// Disposable signing keys that seal any statement.
    private struct Publisher {
        let classical = Curve25519.Signing.PrivateKey()
        let quantum: MLDSA65.PrivateKey
        var keys: UpdateKeys {
            UpdateKeys(ed25519: classical.publicKey.rawRepresentation, mlDSA65: quantum.publicKey.rawRepresentation)
        }

        init() throws { quantum = try MLDSA65.PrivateKey() }

        func seal(_ release: UpdateManifest, next: Publisher? = nil) throws -> Data {
            let payload = try JSONEncoder().encode(release)
            let later = try next.map {
                try UpdateManifest.Envelope.Signatures(
                    ed25519: $0.classical.signature(for: payload), mlDSA65: $0.quantum.signature(for: payload))
            }
            return try JSONEncoder().encode(
                UpdateManifest.Envelope(
                    payload: payload, ed25519: classical.signature(for: payload),
                    mlDSA65: quantum.signature(for: payload), next: later))
        }
    }

    private static func release(_ build: Int) -> UpdateManifest {
        UpdateManifest(
            product: "Plume-macOS-arm64-stable-v1", build: build, bytes: 7,
            digest: Data(SHA256.hash(data: Data("offline".utf8))), revision: String(repeating: "a", count: 64),
            version: "0.1.1")
    }

    /// Someone on the network could otherwise offer an old, real release forever.
    @MainActor @Test func `An older feed is refused even without a Chromium decision`() throws {
        let publisher = try Publisher()
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let app = URL.temporaryDirectory
        func accept(_ release: UpdateManifest) throws {
            try BrowserUpdates().accept(
                release, data: publisher.seal(release), keys: publisher.keys, app: app, defaults: defaults)
        }
        try accept(Self.release(42))
        try accept(Self.release(42))
        #expect(throws: BrowserUpdates.Issue.self) { try accept(Self.release(41)) }
        var changed = Self.release(42)
        changed.secureBuild = 1
        #expect(throws: BrowserUpdates.Issue.self) { try accept(changed) }
        try accept(Self.release(43))
        #expect(throws: BrowserUpdates.Issue.self) { try accept(Self.release(42)) }
    }

    @Test func `Dates, safe builds and macOS versions must make sense`() throws {
        let publisher = try Publisher()
        func reads(_ change: (inout UpdateManifest) -> Void) throws -> Bool {
            var release = Self.release(42)
            change(&release)
            return try UpdateManifest.authenticated(publisher.seal(release), keys: publisher.keys) == release
        }
        #expect(try reads { _ in })
        #expect(try reads { ($0.issued, $0.expires) = (1000, 2000) })
        #expect(try !reads { $0.issued = 1000 })
        #expect(try !reads { $0.expires = 1000 })
        #expect(try !reads { ($0.issued, $0.expires) = (2000, 2000) })
        #expect(try !reads { ($0.issued, $0.expires) = (1, 367 * 86400) })
        #expect(try reads { $0.secureBuild = 42 })
        #expect(try !reads { $0.secureBuild = 43 })
        #expect(try !reads { $0.secureBuild = 0 })
        #expect(try reads { $0.systems = ["26": "26.7.5", "27": "27.3"] })
        for wrong in [["27": "26.7.5"], ["27": "27"], ["27": "27.3.1.4"], ["27": "27.x"], ["27": "27.3 "], [:]] {
            #expect(try !reads { $0.systems = wrong })
        }
        #expect(try !reads { $0.nextKeys = UpdateKeys(ed25519: Data(), mlDSA65: Data()) })
    }

    @Test func `A feed says what is urgent, old or missing on this Mac`() {
        var release = Self.release(42)
        #expect(!release.critical(for: 1))
        #expect(!release.expired(at: .distantFuture))
        release.secureBuild = 40
        #expect(release.critical(for: 39))
        #expect(!release.critical(for: 40))
        release.expires = 2000
        #expect(!release.expired(at: Date(timeIntervalSince1970: 1999)))
        #expect(release.expired(at: Date(timeIntervalSince1970: 2000)))
        release.systems = ["26": "26.7.5", "27": "27.3"]
        func missing(_ major: Int, _ minor: Int, _ patch: Int) -> String? {
            release.missingSystem(
                OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: patch))
        }
        #expect(missing(26, 7, 4) == "26.7.5")
        #expect(missing(26, 0, 0) == "26.7.5")
        #expect(missing(26, 7, 5) == nil)
        #expect(missing(26, 8, 0) == nil)
        #expect(missing(27, 2, 9) == "27.3")
        #expect(missing(27, 3, 0) == nil)
        #expect(missing(27, 3, 1) == nil)
        #expect(missing(28, 0, 0) == nil)
    }

    /// Only the current keys together can name the ones that follow, and both kinds of copies read the same feed.
    @Test func `The publisher can replace its keys`() throws {
        let current = try Publisher()
        let next = try Publisher()
        let stranger = try Publisher()
        var release = Self.release(42)
        release.nextKeys = next.keys
        let feed = try current.seal(release, next: next)
        #expect(feed.count <= 16384)
        #expect(UpdateManifest.authenticated(feed, keys: current.keys) == release)
        #expect(UpdateManifest.authenticated(feed, keys: next.keys) == release)
        #expect(UpdateManifest.authenticated(feed, keys: stranger.keys) == nil)
        // One key of each pair is never enough.
        for mixed in [
            UpdateKeys(ed25519: current.keys.ed25519, mlDSA65: next.keys.mlDSA65),
            UpdateKeys(ed25519: next.keys.ed25519, mlDSA65: current.keys.mlDSA65),
        ] {
            #expect(UpdateManifest.authenticated(feed, keys: mixed) == nil)
            #expect(!release.accepts(mixed, from: current.keys))
        }
        #expect(release.accepts(next.keys, from: current.keys))
        #expect(release.accepts(current.keys, from: current.keys))
        #expect(!release.accepts(stranger.keys, from: current.keys))
        #expect(!Self.release(42).accepts(next.keys, from: current.keys))
    }

    /// The installer has no sandbox, and the browser’s folder is not a safe place for it.
    @Test func `The installer opens only an ordinary file and keeps to it`() throws {
        let base = URL.temporaryDirectory.resolvingSymlinksInPath().appending(path: UUID().uuidString)
        let folder = base.appending(path: "PlumeUpdate")
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: base) }
        let archive = folder.appending(path: "Plume.zip")
        let outside = base.appending(path: "outside")
        try Data("offline".utf8).write(to: outside)
        let updates = try UpdateFolder(folder)
        #expect(throws: CocoaError.self) { try updates.open("Plume.zip", limit: 100) }
        try files.createSymbolicLink(at: archive, withDestinationURL: outside)
        #expect(throws: CocoaError.self) { try updates.open("Plume.zip", limit: 100) }
        try files.removeItem(at: archive)
        try files.linkItem(at: outside, to: archive)
        #expect(throws: CocoaError.self) { try updates.open("Plume.zip", limit: 100) }
        try files.removeItem(at: archive)
        // A pipe would keep the installer waiting forever.
        #expect(unsafe mkfifo(archive.path(percentEncoded: false), 0o600) == 0)
        #expect(throws: CocoaError.self) { try updates.open("Plume.zip", limit: 100) }
        try files.removeItem(at: archive)
        try Data().write(to: archive)
        #expect(throws: CocoaError.self) { try updates.open("Plume.zip", limit: 100) }
        try Data("offline".utf8).write(to: archive)
        #expect(throws: CocoaError.self) { try updates.open("Plume.zip", limit: 6) }
        let file = try updates.open("Plume.zip", limit: 7)
        // Another file takes the name after the check.
        try files.removeItem(at: archive)
        try Data("changed".utf8).write(to: archive)
        #expect(try Self.release(42).stage(file, at: base.appending(path: "copy")))
        updates.remove("Plume.zip", file)
        #expect(try Data(contentsOf: archive) == Data("changed".utf8))
        updates.remove("Plume.zip", try updates.open("Plume.zip", limit: 100))
        #expect(!files.fileExists(atPath: archive.path(percentEncoded: false)))
        let link = base.appending(path: "link")
        try files.createSymbolicLink(at: link, withDestinationURL: base)
        #expect(throws: CocoaError.self) { _ = try UpdateFolder(link.appending(path: "PlumeUpdate")) }
    }

    @MainActor @Test func `Every space shares one release check`() async throws {
        let root = WindowSessions(key: nil, store: FakeTabStore())
        let studio = SpaceListing(SpaceDetails(id: UUID(), name: "Studio", position: 1))
        await root.directory.load()
        #expect(await root.directory.save(root.directory.listings + [studio], removing: nil))
        let child = try #require(root.directory.select(studio.id, in: UUID()))
        #expect(child !== root && child.proxy === root.proxy)
        #expect(child.updates === root.updates)
        #expect(!root.updates.ready && !root.updates.critical && root.updates.missingSystem == nil)
    }

    @MainActor @Test func trafficRespectsProxyPolicy() {
        #expect(BrowserUpdates.permitted(ProxyController()))
        var blocked = ProxyConfigurationSet.empty
        blocked.manualKillSwitch = true
        #expect(!BrowserUpdates.permitted(ProxyController(initial: blocked)))
        blocked.manualKillSwitch = false
        let space = UUID()
        blocked.spaces[space] = SpaceProxyConfig()
        #expect(BrowserUpdates.permitted(ProxyController(initial: blocked)))
        blocked.services = ProxyServices(pauseUpdates: true)
        blocked.spaces[space]?.mode = .allTraffic
        #expect(!BrowserUpdates.permitted(ProxyController(initial: blocked)))
        blocked.services = ProxyServices(updateEndpoint: UUID())
        #expect(!BrowserUpdates.permitted(ProxyController(initial: blocked)))
    }

    @Test func redirectsStayAtReleaseHosts() throws {
        for link in [
            "https://example.com/Plume.zip", "https://github.com/other/repo",
            "https://github.com.example.com/ColeMacGrath/Plume/releases/download/file",
            "https://user@github.com/ColeMacGrath/Plume/releases/download/file",
            "https://release-assets.githubusercontent.com:8443/github-production-release-asset/1",
            "https://github.com/ColeMacGrath/Plume/releases/download/../../../../other/repo/file",
            "https://github.com/ColeMacGrath/Plume/releases/download/%2e%2e/%2E./other",
        ] {
            let denied = try #require(URL(string: link))
            #expect(!UpdateTransport.allowed(denied))
        }
        let url = try #require(
            URL(string: "https://github.com/ColeMacGrath/Plume/releases/download/build-42/Plume.zip"))
        #expect(UpdateTransport.allowed(url))
    }

    @Test func onlyInstalledCopiesAreEligible() {
        let home = URL(filePath: "/Users/you")
        for path in [
            "/Volumes/Plume/Plume.app", "/Users/you/Downloads/Plume.app",
            "/private/var/AppTranslocation/Plume.app", "/Applications/Copy.app",
        ] {
            #expect(!UpdateManifest.installed(URL(filePath: path), home: home))
        }
        #expect(UpdateManifest.installed(URL(filePath: "/Applications/Plume.app"), home: home))
        #expect(UpdateManifest.installed(home.appending(path: "Applications/Plume.app"), home: home))
    }

    @Test func offlineDownloadReportsRealBytesAndRejectsOversize() async throws {
        let source = try #require(
            URL(string: "https://github.com/ColeMacGrath/Plume/releases/download/build-7/Plume.zip"))
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [OfflineDownload.self]
        let (values, report) = AsyncStream<Int>.makeStream()
        try await UpdateTransport.download(source, to: file, limit: 65536, configuration: configuration) {
            report.yield($0)
        }
        report.finish()
        var percentages: [Int] = []
        for await value in values { percentages.append(value) }
        #expect(percentages.last == 100)
        #expect(try Data(contentsOf: file) == Data(repeating: 65, count: 65536))
        try FileManager.default.removeItem(at: file)
        await #expect(throws: URLError.self) {
            try await UpdateTransport.download(source, to: file, limit: 100, configuration: configuration) { _ in }
        }
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @MainActor @Test func localBuildDoesNotContactTheFeed() {
        let updates = BrowserUpdates()
        updates.check(ProxyController(), requested: true)
        #expect(updates.status == .failed(.local))
    }
}

/// Responds entirely in memory.
///
/// Never forwards a test request to a release host.
private nonisolated final class OfflineDownload: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url,
            let response = HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Length": "65536"])
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        for _ in 0..<4 { client?.urlProtocol(self, didLoad: Data(repeating: 65, count: 16384)) }
        client?.urlProtocolDidFinishLoading(self)
    }
}
