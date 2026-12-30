import Foundation
import Network
import Synchronization
import Testing

@testable import Plume

/// Checks who may sign Chromium’s security list and when Plume may ask for one, without a network.
@Suite(.serialized) @MainActor
struct SecurityListTests {
    private let packages = ChromePackageTests()
    private let owner = ChromePackageTests.Signer.curve()
    private let store = ChromePackageTests.Signer.curve()

    /// Builds a signed list with an invented owner and store.
    func package(
        _ version: String, kind: String = "CRLSet", signers: [ChromePackageTests.Signer]? = nil, length: Int? = nil
    ) throws -> Data {
        let header = Data(#"{"Version":0,"ContentType":"\#(kind)","Sequence":7,"NumParents":0}"#.utf8)
        let size = length ?? header.count
        let list = Data([UInt8(size & 255), UInt8(size >> 8)]) + header
        let archive = try ChromeArchiveTests.zip([
            .init(name: "manifest.json", body: Data(#"{"version":"\#(version)"}"#.utf8)),
            .init(name: "crl-set", body: list),
        ])
        return try packages.package(owner, signers ?? [owner, store], content: archive)
    }

    /// Checks a package against those invented signers.
    func read(_ data: Data) throws -> SecurityList {
        try SecurityList(data, id: packages.id(owner), publisher: packages.hash(store))
    }

    @Test func onlyGoogleSignedListsOpen() throws {
        let good = try package("11009")
        let list = try read(good)
        #expect(list.version == "11009")
        #expect(list.bytes.dropFirst(2).starts(with: Data("{\"Version\":0".utf8)))
        // The real signers never saw this fixture.
        #expect(throws: ChromePackage.Failure.mismatch) { try SecurityList(good) }
        #expect(throws: ChromePackage.Failure.unpublished) { try read(package("11009", signers: [owner])) }
        var changed = good
        changed[changed.endIndex - 1] ^= 1
        #expect(throws: ChromePackage.Failure.signature) { try read(changed) }
        for bad in [
            try package("11009", kind: "CRLSetDelta"), try package("11009", length: 60_000), try package("1;2"),
            try package(""),
        ] {
            #expect(throws: ChromePackage.Failure.malformed) { try read(bad) }
        }
    }

    @Test func olderListsNeverReplaceNewerOnes() throws {
        let list = try read(package("11009"))
        #expect(list.isNewer(than: nil))
        #expect(list.isNewer(than: "9999"))
        #expect(!list.isNewer(than: "11009"))
        #expect(!list.isNewer(than: "11010"))
    }

    // MARK: Routes

    private func rules(_ edit: (inout ProxyConfigurationSet, UUID, UUID) -> Void) -> ProxyController {
        var rules = ProxyConfigurationSet.empty
        let near = ProxyEndpoint(name: "Near", scheme: .http, host: "127.0.0.1", port: 9)
        let far = ProxyEndpoint(name: "Far", scheme: .socks5, host: "127.0.0.1", port: 10)
        rules.endpoints = [near, far]
        edit(&rules, near.id, far.id)
        return ProxyController(initial: rules)
    }

    private func route(_ proxy: ProxyController) -> Int? {
        proxy.updateRoute(hosts: SecurityLists.hosts, everySpace: true)?.count
    }

    @Test func everySpaceMustAllowTheRoute() throws {
        #expect(route(ProxyController()) == 0)
        #expect(route(rules { rules, _, _ in rules.manualKillSwitch = true }) == nil)
        // One space behind a proxy moves the shared download there, even though other spaces connect directly.
        let single = rules { rules, near, _ in
            rules.spaces[UUID()] = SpaceProxyConfig(mode: .allTraffic, defaultEndpointID: near)
            rules.spaces[UUID()] = SpaceProxyConfig(mode: .direct)
        }
        #expect(route(single) == 1)
        // Plume’s own updates keep their earlier rule.
        #expect(single.updateRoute()?.count == 0)
        #expect(
            route(
                rules { rules, near, far in
                    rules.spaces[UUID()] = SpaceProxyConfig(mode: .allTraffic, defaultEndpointID: near)
                    rules.spaces[UUID()] = SpaceProxyConfig(mode: .allTraffic, defaultEndpointID: far)
                }) == nil)
        #expect(
            route(
                rules { rules, _, _ in
                    rules.spaces[UUID()] = SpaceProxyConfig(mode: .allTraffic, defaultEndpointID: UUID())
                }) == nil)
        let blocked = try #require(ProxyRule(rawPattern: "gvt1.com", action: .block))
        #expect(route(rules { rules, _, _ in rules.spaces[UUID()] = SpaceProxyConfig(rules: [blocked]) }) == nil)
        let path = try #require(ProxyRule(rawPattern: "clients2.google.com/service", action: .block))
        #expect(route(rules { rules, _, _ in rules.spaces[UUID()] = SpaceProxyConfig(rules: [path]) }) == nil)
        #expect(
            route(rules { rules, _, _ in rules.spaces[UUID()] = SpaceProxyConfig(mode: .direct, rules: [path]) }) == 0)
        #expect(
            route(
                rules { rules, near, _ in
                    rules.services = ProxyServices(pauseUpdates: true)
                    rules.spaces[UUID()] = SpaceProxyConfig(mode: .allTraffic, defaultEndpointID: near)
                }) == nil)
    }

    // MARK: Updates

    /// One test’s own choice, folder and offline service.
    private struct Setup {
        let lists: SecurityLists
        let used: Mutex<[String]>.Box
        let defaults: UserDefaults
        let folder: URL
        let source: SecurityLists.Source
    }

    private func setup(connects: Bool = true, offline: Bool = true) throws -> Setup {
        let name = "SecurityListTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        let folder = URL.temporaryDirectory.appending(path: name, directoryHint: .isDirectory)
        let used = Mutex<[String]>.Box()
        OfflineLists.reset()
        let source = SecurityLists.Source(
            id: packages.id(owner), publisher: packages.hash(store), oldest: "11009", scope: name,
            chromium: "156.0.1.2", connects: connects,
            configuration: { route in
                let configuration = BoundedDownload.configuration(route)
                if offline { configuration.protocolClasses = [OfflineLists.self] }
                return configuration
            },
            use: { list in
                used.add(list.version)
                return .confirmed
            })
        return Setup(
            lists: SecurityLists(defaults: defaults, folder: folder, source: source), used: used, defaults: defaults,
            folder: folder, source: source)
    }

    private func answer(_ version: String) -> Data {
        let app = #"<app appid="\#(packages.id(owner))"><updatecheck status="ok" version="\#(version)"/></app>"#
        return Data("<gupdate>\(app)</gupdate>".utf8)
    }

    @Test func aNewListIsCheckedSavedAndUsedAgain() async throws {
        let setup = try setup()
        defer { try? FileManager.default.removeItem(at: setup.folder) }
        OfflineLists.serve(answer: answer("11009"), package: try package("11009"))
        let start = Date.now
        setup.lists.update(proxy: ProxyController(), now: start)
        await setup.lists.job?.value
        #expect(setup.used.values == ["11009"])
        #expect(setup.lists.checked == start)
        #expect(setup.lists.delivery == .confirmed)
        #expect(OfflineLists.hosts == ["clients2.google.com", "clients2.google.com", "edgedl.me.gvt1.com"])
        // Nothing more for six hours, then only the short question.
        setup.lists.update(proxy: ProxyController(), now: start + 3600)
        #expect(setup.lists.job == nil)
        setup.lists.update(proxy: ProxyController(), now: start + 7 * 3600)
        await setup.lists.job?.value
        #expect(OfflineLists.hosts.count == 4)
        #expect(setup.used.values == ["11009"])
        // An engine that starts later gets the saved list, unless its file changed.
        await setup.lists.engineStarted()
        #expect(setup.used.values.count == 2)
        let file = setup.folder.appending(path: "SecurityList.crx3")
        var changed = try Data(contentsOf: file)
        changed[changed.endIndex - 1] ^= 1
        try changed.write(to: file)
        await setup.lists.engineStarted()
        #expect(setup.lists.checked == nil)
        #expect(setup.used.values.count == 2)
    }

    @Test func aReplayedOrForgedListIsRefused() async throws {
        let setup = try setup()
        defer { try? FileManager.default.removeItem(at: setup.folder) }
        OfflineLists.serve(answer: answer("11009"), package: try package("11009"))
        setup.lists.update(proxy: ProxyController())
        await setup.lists.job?.value
        let later = Date.now + 7 * 3600
        // The answer promises a newer list, but the signed package is an old one.
        OfflineLists.serve(answer: answer("11010"), package: try package("11008"))
        setup.lists.update(proxy: ProxyController(), now: later)
        await setup.lists.job?.value
        OfflineLists.serve(answer: answer("11010"), package: try package("11010", signers: [owner]))
        setup.lists.update(proxy: ProxyController(), now: later + 700)
        await setup.lists.job?.value
        #expect(setup.used.values == ["11009"])
        #expect(try read(Data(contentsOf: setup.folder.appending(path: "SecurityList.crx3"))).version == "11009")
        // An error from the service isn’t a successful check either.
        let checked = setup.lists.checked
        let refusal = #"<app appid="\#(packages.id(owner))" status="error-unknownApplication"/>"#
        OfflineLists.serve(answer: Data(refusal.utf8), package: Data())
        setup.lists.update(proxy: ProxyController(), now: later + 1400)
        await setup.lists.job?.value
        #expect(setup.lists.checked == checked)
        // A redirect to any other host ends the download.
        OfflineLists.serve(
            answer: answer("11010"), package: try package("11010"), redirect: "https://edgedl.me.gvt1.com.example.com/")
        setup.lists.update(proxy: ProxyController(), now: later + 2100)
        await setup.lists.job?.value
        #expect(setup.used.values == ["11009"])
        #expect(!OfflineLists.hosts.contains { $0.hasSuffix("example.com") })
    }

    /// A new installation has no list to compare with, so Plume’s own floor refuses an old signed one.
    @Test func listsOlderThanPlumeAreRefused() async throws {
        let setup = try setup()
        defer { try? FileManager.default.removeItem(at: setup.folder) }
        OfflineLists.serve(answer: answer("11008"), package: try package("11008"))
        setup.lists.update(proxy: ProxyController(), now: .now)
        await setup.lists.job?.value
        #expect(setup.used.values.isEmpty && setup.lists.checked == nil)
        try FileManager.default.createDirectory(at: setup.folder, withIntermediateDirectories: true)
        try package("11008").write(to: setup.folder.appending(path: "SecurityList.crx3"))
        await setup.lists.engineStarted()
        #expect(setup.used.values.isEmpty)
    }

    /// Only an answer about this component, with nothing wrong at either level, counts as a check.
    @Test(arguments: [
        (#"<app appid="ID" status="ok"><updatecheck status="ok" version="1"/></app>"#, true),
        (#"<app appid="ID"><updatecheck status="noupdate"/></app>"#, true),
        (#"<app status='ok' appid='ID'><updatecheck status='noupdate'/></app>"#, true),
        (#"<app appid="ID" status="error-internal"><updatecheck status="ok" version="1"/></app>"#, false),
        (#"<app appid="ID" status="ok"><updatecheck status="error-internal"/></app>"#, false),
        (#"<app appid="ID" status="ok"><updatecheck version="1"/></app>"#, false),
        (#"<app appid="ID" status="ok"/><app appid="other"><updatecheck status="ok"/></app>"#, false),
        (#"<app appid="other"><updatecheck status="noupdate"/></app>"#, false),
        (#"<app name="appid=ID"><updatecheck status="noupdate"/></app>"#, false),
        ("", false),
    ])
    func onlyARealAnswerCounts(answer: String, counts: Bool) {
        let id = SecurityList.id
        let data = Data("<gupdate>\(answer.replacing("ID", with: id))</gupdate>".utf8)
        let verdict = ChromeUpdates.read(data, for: [id])[id]
        #expect((verdict != nil && verdict != .failed) == counts)
    }

    /// An error that still names a version is tried again after ten minutes, not six hours.
    @Test func aRefusedCheckIsTriedAgainSoon() async throws {
        let setup = try setup()
        defer { try? FileManager.default.removeItem(at: setup.folder) }
        let bad = String(decoding: answer("11009"), as: UTF8.self)
            .replacing(#"status="ok""#, with: #"status="error-hash""#)
        OfflineLists.serve(answer: Data(bad.utf8), package: try package("11009"))
        let start = Date.now
        setup.lists.update(proxy: ProxyController(), now: start)
        await setup.lists.job?.value
        #expect(setup.lists.checked == nil && setup.used.values.isEmpty)
        setup.lists.update(proxy: ProxyController(), now: start + 300)
        #expect(setup.lists.job == nil)
        OfflineLists.serve(answer: answer("11009"), package: try package("11009"))
        setup.lists.update(proxy: ProxyController(), now: start + 700)
        await setup.lists.job?.value
        #expect(setup.used.values == ["11009"])
    }

    @Test func nothingIsContactedWhenOffOrBlocked() async throws {
        let setup = try setup()
        defer { try? FileManager.default.removeItem(at: setup.folder) }
        OfflineLists.serve(answer: answer("11009"), package: try package("11009"))
        setup.lists.update(proxy: nil)
        #expect(setup.lists.job == nil)
        let blocked = rules { rules, _, _ in rules.manualKillSwitch = true }
        #expect(!SecurityLists.permitted(blocked))
        setup.lists.update(proxy: blocked)
        await setup.lists.job?.value
        #expect(OfflineLists.hosts.isEmpty)
        // A blocked try doesn’t delay the next allowed one.
        setup.lists.update(proxy: ProxyController())
        await setup.lists.job?.value
        #expect(setup.used.values == ["11009"])
        let count = OfflineLists.hosts.count
        setup.lists.enabled = false
        #expect(!FileManager.default.fileExists(atPath: setup.folder.appending(path: "SecurityList.crx3").path))
        setup.lists.update(proxy: ProxyController(), now: .now + 7 * 3600)
        await setup.lists.engineStarted()
        #expect(setup.lists.job == nil)
        #expect(OfflineLists.hosts.count == count)
        #expect(!SecurityLists(defaults: setup.defaults, folder: setup.folder, source: setup.source).enabled)
        // This development copy never starts by itself.
        let quiet = try self.setup(connects: false)
        quiet.lists.update(proxy: ProxyController())
        #expect(quiet.lists.job == nil)
        #expect(!SecurityLists.Source().connects)
    }

    @Test func aRuleChangeStopsADownload() async throws {
        let setup = try setup()
        defer { try? FileManager.default.removeItem(at: setup.folder) }
        OfflineLists.serve(answer: answer("11009"), package: try package("11009"), waits: true)
        let proxy = ProxyController()
        setup.lists.update(proxy: proxy)
        try await until { !OfflineLists.hosts.isEmpty }
        _ = await proxy.setManualKillSwitch(true)
        await setup.lists.job?.value
        #expect(setup.used.values.isEmpty)
        #expect(setup.lists.checked == nil)
    }

    @Test func aProxyThatIsDownMeansNoList() async throws {
        // The real transport runs here. Nothing listens on the proxy’s port, so a request can’t leave this Mac.
        let setup = try setup(offline: false)
        defer { try? FileManager.default.removeItem(at: setup.folder) }
        let proxy = rules { rules, near, _ in
            rules.spaces[UUID()] = SpaceProxyConfig(mode: .allTraffic, defaultEndpointID: near)
        }
        setup.lists.update(proxy: proxy)
        await setup.lists.job?.value
        #expect(setup.used.values.isEmpty)
        #expect(setup.lists.checked == nil)
    }

    private func until(_ done: () -> Bool) async throws {
        for _ in 0..<200 where !done() { try await Task.sleep(for: .milliseconds(20)) }
        #expect(done())
    }
}

extension Mutex<[String]> {
    /// Versions given to the engine, in order.
    nonisolated final class Box: Sendable {
        private let list = Mutex<[String]>([])
        /// Everything recorded so far.
        var values: [String] { list.withLock { $0 } }
        /// Records one version.
        ///
        /// - Parameter value: The list’s version.
        func add(_ value: String) { list.withLock { $0.append(value) } }
    }
}

/// Plays Google’s two servers in memory and records every host that Plume asks.
private nonisolated final class OfflineLists: URLProtocol {
    private struct State {
        var hosts: [String] = []
        var answer = Data()
        var package = Data()
        var redirect = "https://edgedl.me.gvt1.com/list.crx3"
        var waits = false
    }
    private static let state = Mutex(State())

    static var hosts: [String] { state.withLock { $0.hosts } }
    static func reset() { state.withLock { $0 = State() } }
    static func serve(answer: Data, package: Data, redirect: String? = nil, waits: Bool = false) {
        state.withLock {
            $0.answer = answer
            $0.package = package
            $0.waits = waits
            if let redirect { $0.redirect = redirect }
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let host = url.host() else { return }
        let state = Self.state.withLock { state in
            state.hosts.append(host)
            return state
        }
        guard !state.waits else { return }
        if url.query()?.contains("response=redirect") == true, let target = URL(string: state.redirect),
            let response = HTTPURLResponse(url: url, statusCode: 302, httpVersion: nil, headerFields: nil)
        {
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: response)
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        let body = host == "clients2.google.com" ? state.answer : state.package
        guard
            let response = HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Length": "\(body.count)"])
        else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
}
