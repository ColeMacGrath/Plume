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
        #expect(try release.stage(source, at: copy))
        try Data([0]).write(to: source)
        #expect(throws: (any Error).self) { try release.stage(source, at: copy) }
        #expect(try release.matches(copy))
        for invalid in [data.dropLast(), data + Data([0]), Data(repeating: 3, count: data.count)] {
            try FileManager.default.removeItem(at: copy)
            try invalid.write(to: source)
            #expect(try !release.stage(source, at: copy))
        }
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
