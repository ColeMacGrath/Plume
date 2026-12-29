import Foundation
import Testing
import WebKit
@testable import Plume

/// Looks for synthetic website data after closing a private session in the hosted Debug sandbox.
@MainActor struct PrivateSessionTests {
    @Test func `Closing a private window leaves no synthetic destination in the Debug container`() async throws {
        let bundle = try #require(Bundle.main.bundleIdentifier)
        let root = URL.homeDirectory.standardizedFileURL
        try #require(bundle.hasSuffix(".debug"))
        #if os(macOS)
            try #require(root.pathComponents.suffix(4) == ["Library", "Containers", bundle, "Data"])
        #endif
        let marker = UUID().uuidString.lowercased()
        try await browse(marker)
        try await Self.search(root, for: marker)
    }

    private func browse(_ marker: String) async throws {
        let privateWindow = PrivateSession(
            hardening: SettingsModel().privateHardening,
            offlineDocument: "<!doctype html><title>\(marker)</title><p>\(marker)</p>")
        let tabs = privateWindow.tabs
        defer { tabs.shutdown() }
        await tabs.restore(UUID())
        let address = try #require(AddressInput.destination("\(marker).example/\(marker)"))
        try #require(tabs.visitFromStart(address))
        let browser = try #require(tabs.current as? BrowserModel)
        let page = browser.navigation
        let view = try #require(browser.open() as? WKWebView)
        view.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
        let limit = ContinuousClock.now + .seconds(10)
        while browser.phase == .loading && .now < limit { try await Task.sleep(for: .milliseconds(10)) }
        try #require(browser.phase == .ready, "\(String(describing: page.failure))")
        try #require(tabs.selected?.address == address)
        #expect(!view.configuration.websiteDataStore.isPersistent)
        #expect(view.configuration.webExtensionController == nil)
        #expect(!tabs.allowsPictures)
        #expect(!tabs.hasPendingWrite)
        #expect(page.scripts === privateWindow.scripts)
        #expect(page.runningScripts)
        if #available(macOS 26.4, *) { #expect(page.activeProtection.hardened) }
        #expect(privateWindow.scripts.allows(address.authority))
        privateWindow.scripts.set(address.authority, allow: false)
        await privateWindow.scripts.flush()
        #expect(!privateWindow.scripts.allows(address.authority))
        let separate = PrivateSession()
        await separate.scripts.prepare()
        #expect(separate.scripts.allows(address.authority))
        #expect(page.onVisit == nil)
        #expect(page.devices == nil)
        #expect(page.downloads === privateWindow.downloads)
        #expect(privateWindow.downloads.privateWindow)
        #expect(privateWindow.downloads.archive == nil)
        #expect(privateWindow.downloads !== separate.downloads)
        #if os(macOS)
            #expect(page.pickFiles == nil)
        #endif
        let commands = WindowCommands(tabs: tabs, library: nil, space: nil)
        #expect(commands.service == nil)
        tabs.togglePin()
        tabs.shutdown()
        #expect(tabs.session.tabs.allSatisfy { $0.address == nil && !$0.pinned })
        #expect(tabs.current == nil)
        #expect(!tabs.canReopen)
        #expect(tabs.scheduledChecks == 0)
    }

    @Test func `Private scan catches a split marker and never accepts a missing root`() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let marker = UUID().uuidString.lowercased()
        await #expect(throws: AuditFailure.disappeared) { try await Self.search(root, for: marker) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "sample")
        for encoding in [String.Encoding.utf8, .utf16LittleEndian, .utf16BigEndian] {
            let bytes = try #require(marker.data(using: encoding))
            try (Data(repeating: 0, count: 65530) + bytes).write(to: file)
            await #expect(throws: AuditFailure.trace) { try await Self.search(root, for: marker) }
        }
    }

    private enum AuditFailure: Error, Equatable {
        case disappeared
        case incomplete
        case unreadable(Int)
        case empty
        case trace
    }

    @concurrent private static func search(_ root: URL, for marker: String) async throws {
        // Other hosted tests can retire temporary files between enumeration and open.
        // Require one complete scan. Never skip a path or retry a marker finding.
        for _ in 0..<2 {
            do {
                return try await scan(root, for: marker)
            } catch AuditFailure.disappeared {
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        try await scan(root, for: marker)
    }

    #if os(iOS) && !targetEnvironment(simulator)
        /// What iOS keeps for itself at the top of every app’s folder.
        ///
        /// An app can neither read nor write it.
        nonisolated private static let sealed: Set = [
            "SystemData", ".com.apple.mobile_container_manager.metadata.plist",
        ]
    #else
        /// Nothing is out of reach here, so every refusal is a failure.
        nonisolated private static let sealed: Set<String> = []
    #endif

    @concurrent private static func scan(_ root: URL, for marker: String) async throws {
        let needles = [String.Encoding.utf8, .utf16LittleEndian, .utf16BigEndian].compactMap { marker.data(using: $0) }
        guard needles.count == 3 else { throw AuditFailure.incomplete }
        var pending = [root]
        var scanned = 0
        // Include hidden items, caches, packages and saved state. Never follow a container redirect.
        do {
            while let directory = pending.popLast() {
                try Task.checkCancellation()
                let keys: Set<URLResourceKey> = [
                    .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isAliasFileKey,
                ]
                let items = try FileManager.default.contentsOfDirectory(
                    at: directory, includingPropertiesForKeys: Array(keys), options: [])
                for item in items {
                    guard !item.lastPathComponent.lowercased().contains(marker) else { throw AuditFailure.trace }
                    if directory == root, sealed.contains(item.lastPathComponent) { continue }
                    let values = try item.resourceValues(forKeys: keys)
                    if values.isSymbolicLink == true || values.isAliasFile == true { continue }
                    if values.isDirectory == true { pending.append(item) }
                    guard values.isRegularFile == true else { continue }
                    let handle = try FileHandle(forReadingFrom: item)
                    defer { try? handle.close() }
                    var bytes = Data()
                    while let chunk = try handle.read(upToCount: 65536), !chunk.isEmpty {
                        try Task.checkCancellation()
                        bytes.append(chunk)
                        guard !needles.contains(where: { bytes.range(of: $0) != nil }) else { throw AuditFailure.trace }
                        bytes = Data(bytes.suffix(2 * marker.utf8.count))
                    }
                    scanned += 1
                }
            }
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            throw AuditFailure.disappeared
        } catch let issue as AuditFailure {
            throw issue
        } catch {
            // Report only the failure code. A filesystem error can include private paths.
            throw AuditFailure.unreadable((error as NSError).code)
        }
        guard scanned > 0 else { throw AuditFailure.empty }
    }
}
