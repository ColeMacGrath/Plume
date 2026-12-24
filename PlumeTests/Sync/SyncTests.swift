import AppKit
import CloudKit
import Foundation
import Testing
@testable import Plume

/// Exercises both replicas without an Apple account or live network.
@MainActor struct SyncTests {
    private final class Replica: SyncService {
        var owner = "first"
        var online = true
        var writes = 0
        var payload: Data?
        var firstFetch: Bool?
        var switched = false
        func account() async throws -> String { owner }
        func fetch(first: Bool) async throws -> Data? {
            firstFetch = first
            guard online else { throw SyncIssue.busy }
            if switched { owner = "second" }
            return payload
        }
        func save(_ bytes: Data) async throws { payload = bytes; writes += 1 }
    }

    private var sample: SyncCollection {
        .init(
            profiles: [
                .init(
                    id: SyncCollection.primary, name: "Personal", tint: .lagoon,
                    bookmarks: [LibraryEntry(address: "https://birds.example", title: "Birds")],
                    pins: [.init(id: UUID(), address: "https://tides.example")])
            ],
            routes: ["birds.example": SyncCollection.primary])
    }

    @Test func offlineEdits() async throws {
        let cloud = Replica()
        let original = sample
        let first = try await SyncCheckpoint.exchange(local: original, previous: nil, service: cloud)
        var left = original
        left.profiles[0].bookmarks[0].title = "Left"
        left.profiles[0].pins.removeAll()
        left.routes.removeAll()
        var right = original
        right.profiles[0].bookmarks[0].title = "Right"
        right.profiles[0].tint = .iris
        right.profiles[0].pins[0] = .init(id: original.profiles[0].pins[0].id, address: "https://new.example/")
        right.profiles.append(.init(id: UUID(), name: "Studio", tint: .rose))
        cloud.online = false
        await #expect(throws: SyncIssue.self) {
            try await SyncCheckpoint.exchange(local: left, previous: first, service: cloud)
        }
        #expect(cloud.writes == 1)
        cloud.online = true
        let a = try await SyncCheckpoint.exchange(local: left, previous: first, service: cloud)
        let b = try await SyncCheckpoint.exchange(local: right, previous: first, service: cloud)
        let final = try await SyncCheckpoint.exchange(local: a.collection, previous: a, service: cloud)
        #expect(final.collection == b.collection)
        #expect(final.collection.profiles.first?.bookmarks.first?.title == "Left")
        #expect(final.collection.profiles.first?.tint == .iris)
        #expect(final.collection.profiles.count == 2)
        #expect(final.collection.profiles[0].pins.isEmpty)
        #expect(final.collection.routes.isEmpty)
        #expect(cloud.writes == 3)
    }

    @Test func rejectUntrustedSnapshots() async throws {
        let cloud = Replica()
        let original = sample
        let first = try await SyncCheckpoint.exchange(local: original, previous: nil, service: cloud)
        cloud.owner = "other"
        await #expect(throws: SyncIssue.self) {
            try await SyncCheckpoint.exchange(local: original, previous: first, service: cloud)
        }
        cloud.owner = "first"
        cloud.payload = nil
        await #expect(throws: SyncIssue.self) {
            try await SyncCheckpoint.exchange(local: original, previous: first, service: cloud)
        }
        cloud.switched = true
        await #expect(throws: SyncIssue.self) {
            try await SyncCheckpoint.exchange(local: original, previous: nil, service: cloud)
        }
        #expect(cloud.writes == 1)
        #expect(throws: SyncIssue.self) {
            try SyncCheckpoint.decode(Data(count: SyncCollection.limit + 1), account: "first")
        }
        var invalid = sample
        invalid.version = 0
        #expect(throws: SyncIssue.self) { try invalid.validate() }
        invalid = sample
        invalid.profiles.append(invalid.profiles[0])
        #expect(throws: SyncIssue.self) { try invalid.validate() }
        invalid = sample
        invalid.routes["unknown.example"] = UUID()
        #expect(throws: SyncIssue.self) { try invalid.validate() }
        for address in [
            "file:///example.html", "http://birds.example", "https://birds.example/login", "", "birds.example",
            "https://", "javascript:alert(1)", "data:text/html,hi", "https://name:word" + "@birds.example",
            "https://birds.example\\@evil.example", "https://birds.example\nevil.example", "https://birds.example:0",
            "https://birds.example/" + String(repeating: "a", count: WebAddress.limit),
        ] {
            invalid = sample
            invalid.profiles[0].pins = [.init(id: UUID(), address: address)]
            #expect(throws: SyncIssue.self) { try invalid.validate() }
        }
    }

    @Test func ordinaryProjection() async throws {
        let id = UUID()
        let store = LocalStorage(temporary: true, initialSpace: id)
        try await store.updateAutoplay(["private.example"], in: id)
        try await store.updateScripts(["blocked.example"], in: id)
        try await store.append(
            [LibraryEntry(address: "https://history.example/", title: "Visit")], to: .history, in: id)
        try await store.append(
            [LibraryEntry(address: "https://saved.example/", title: "Saved", picture: Data([1, 2]))], to: .bookmarks,
            in: id)
        let stored = try await store.sharedItems(initial: id)
        let data = String(decoding: try JSONEncoder().encode(stored), as: UTF8.self)
        #expect(
            !data.contains("history.example") && !data.contains("private.example") && !data.contains("blocked.example"))
        #expect(stored.first?.bookmarks.count == 1)
        #expect(stored.first?.bookmarks.first?.picture == nil)
        var edited = stored
        edited[0].name = "Local"
        edited[0].bookmarks.removeAll()
        try await store.installShared(initial: id, previous: stored, next: edited)
        #expect(try await store.sharedItems(initial: id) == edited)
        let space = try #require(try await store.spaces().first)
        #expect(space.autoplaySites == ["private.example"])
        #expect(space.blockedScripts == ["blocked.example"])
        await #expect(throws: SyncIssue.self) {
            try await store.installShared(initial: id, previous: stored, next: stored)
        }
    }

    @Test func customPins() async throws {
        let cloud = Replica()
        let original = sample
        let old = try await SyncCheckpoint.exchange(local: original, previous: nil, service: cloud)
        #expect(old.collection.version == 1)
        let image = NSImage(size: CGSize(width: 100, height: 50), flipped: false) { rect in
            NSColor.blue.setFill()
            rect.fill()
            return true
        }
        let tiff = try #require(image.tiffRepresentation)
        let rep = try #require(NSBitmapImageRep(data: tiff))
        let png = try #require(rep.representation(using: .png, properties: [:]))
        let icon = try #require(await PinArtwork.thumbnail(png))
        #expect(icon.image.width == 112 && icon.image.height == 112)
        let compact = try JSONDecoder().decode(PinArtwork.self, from: JSONEncoder().encode(icon))
        #expect(compact.image.width == 32 && compact.image.height == 32)
        #expect(compact.restoringDetail(Data([1])).image.width == 32)
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".png")
        try png.write(to: url, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(await PinArtwork.load(url) == icon)
        #expect(await PinArtwork.load(url.deletingLastPathComponent()) == nil)
        #expect(await PinArtwork.thumbnail(Data([1, 2])) == nil)
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(PinArtwork.self, from: JSONEncoder().encode(Data([1])))
        }
        var first = original
        first.profiles[0].pins[0].customName = "Garden"
        let a = try await SyncCheckpoint.exchange(local: first, previous: old, service: cloud)
        #expect(a.collection.version == 2)
        var second = original
        second.profiles[0].pins[0].artwork = icon
        let b = try await SyncCheckpoint.exchange(local: second, previous: old, service: cloud)
        let result = try await SyncCheckpoint.exchange(local: first, previous: a, service: cloud)
        let pin = result.collection.profiles[0].pins[0]
        #expect(pin.customName == "Garden" && pin.artwork == icon)
        #expect(b.collection == result.collection)
        var reset = result.collection
        reset.profiles[0].pins[0].customName = nil
        reset.profiles[0].pins[0].artwork = nil
        let cleared = try await SyncCheckpoint.exchange(local: reset, previous: result, service: cloud)
        #expect(cleared.collection == reset)
        reset.profiles[0].pins[0].customName = "Bad\nName"
        #expect(throws: (any Error).self) { try reset.validate() }

        let store = FakeTabStore()
        let tabs = TabsModel(store: store, usesStartPage: true) { _ in FakeTabPage() }
        await tabs.restore(UUID())
        defer { tabs.shutdown() }
        let address = try #require(AddressInput.destination("birds.example"))
        let item = Tab(address: address, pinned: true, pinTitle: "Birds", state: .closed)
        try tabs.applyPins(managed: [], incoming: [item])
        #expect(tabs.customize(item, name: " Garden ", artwork: icon))
        #expect(!tabs.customize(item, name: "Overwrite", artwork: nil))
        #expect(tabs.retainPinsOnClose())
        let data = try JSONEncoder().encode(SavedTabs(tabs.session, includingIcons: true))
        let saved = try #require(try SavedTabs.restore(data).tabs.first)
        #expect(saved.artwork?.image.width == 112)
        let many = (0..<12).map { _ in
            Tab(address: address, pinned: true, artwork: icon, state: .closed)
        }
        let session = TabSession(tabs: many, selection: nil)
        let restored = try SavedTabs.restore(JSONEncoder().encode(SavedTabs(session, includingIcons: true)))
        #expect(restored.tabs.compactMap { $0.artwork?.image.width } == Array(repeating: 112, count: 10) + [32, 32])
        #expect(saved.pinCaption == "Garden" && saved.artwork == icon && saved.state == .closed)
        let backup = try JSONEncoder().encode(SavedTabs(tabs.session))
        let exported = try #require(try SavedTabs.restore(backup).tabs.first)
        #expect(exported.customName == nil && exported.artwork == nil)
        tabs.select(item.id)
        try tabs.applyPins(managed: [item.id], incoming: [item])
        #expect(tabs.selected?.pinCaption == "Birds" && tabs.selected?.artwork == nil)
        #expect(tabs.selected?.state == .open)
    }

    @Test func closedPins() async throws {
        let store = FakeTabStore()
        let tabs = TabsModel(store: store) { _ in FakeTabPage() }
        let secret = TabsModel(store: nil) { _ in FakeTabPage() }
        await tabs.restore(UUID())
        await secret.restore(UUID())
        defer { tabs.shutdown(); secret.shutdown() }
        let initial = tabs.selected?.id
        let address = try #require(AddressInput.destination("birds.example"))
        let item = Tab(address: address, pinned: true, state: .closed)
        #expect(throws: (any Error).self) { try secret.applyPins(managed: [], incoming: [item]) }
        #expect(!secret.customize(item, name: "Temporary", artwork: nil))
        try tabs.applyPins(managed: [], incoming: [item])
        #expect(tabs.session.tabs.first == item)
        #expect(tabs.selected?.id == initial)
        try tabs.applyPins(managed: [item.id], incoming: [])
        #expect(tabs.pinCount == 0)
        #expect(tabs.selected?.id == initial)
    }

    @Test func consent() async throws {
        var runs = 0
        let model = SyncModel { runs += 1 }
        model.changed()
        model.refresh()
        #expect(!model.enabled && !model.running && runs == 0)
        model.enable(true)
        while model.running { await Task.yield() }
        #expect(runs == 1 && model.last != nil)
        model.enable(false)
        model.refresh()
        #expect(!model.running && runs == 1)
    }

    @Test func missingZoneDuringFirstSync() throws {
        let id = CKRecord.ID(
            recordName: "item", zoneID: .init(zoneName: "Fixture", ownerName: CKCurrentUserDefaultName))
        let other = CKRecord.ID(recordName: "other")
        func partial(_ errors: [CKRecord.ID: Error]) -> CKError {
            CKError(.partialFailure, userInfo: [CKPartialErrorsByItemIDKey: errors])
        }
        let missing = CKError(.zoneNotFound)
        let reset = CKError(.zoneNotFound, userInfo: [CKErrorUserDidResetEncryptedDataKey: true])
        for error in [missing, partial([id: missing])] {
            #expect(try CloudService.needsZone(error, for: id, first: true))
            #expect(throws: SyncIssue.missing) { try CloudService.needsZone(error, for: id, first: false) }
        }
        #expect(try !CloudService.needsZone(partial([id: CKError(.unknownItem)]), for: id, first: true))
        for error in [
            reset, partial([id: reset]), CKError(.userDeletedZone), partial([other: missing]),
            partial([id: missing, other: CKError(.permissionFailure)]), CKError(.networkUnavailable),
        ] {
            #expect(throws: (any Error).self) { try CloudService.needsZone(error, for: id, first: true) }
        }
        #expect(SyncIssue.report(CKError(.networkUnavailable)) == .offline)
        #expect(SyncIssue.report(CKError(.notAuthenticated)) == .account)
        #expect(SyncIssue.report(CKError(.serverRejectedRequest)) == .busy)
    }

    @Test func independentConsent() async throws {
        let suite = "sync-fixture-" + UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        prefs.set(Data([1]), forKey: SyncEnvironment.legacyKey)
        prefs.set(true, forKey: "sync.enabled")
        prefs.set(Date(), forKey: "sync.last")
        var runs = 0
        let app = SyncModel(defaults: prefs, environment: .production, scope: suite) {
            runs += 1
            prefs.set(Data([2]), forKey: SyncEnvironment.production.checkpointKey)
        }
        #expect(!app.enabled && app.last == nil && runs == 0)
        app.enable(true)
        while app.running { await Task.yield() }
        #expect(runs == 1 && app.last != nil && app.enabled)
        let dev = SyncModel(defaults: prefs, environment: .development, scope: suite) {}
        let same = SyncModel(defaults: prefs, environment: .production, scope: suite) {}
        #expect(!dev.enabled && dev.last == nil)
        #expect(same.enabled && same.last != nil)
        #expect(prefs.data(forKey: SyncEnvironment.legacyKey) == Data([1]))
    }

    /// Nothing outside Plume can turn sync on, or make it start over by deleting what it remembers.
    @Test func consentAndHistoryNeedPlume() async throws {
        let suite = "sync-fixture-" + UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let environment = SyncEnvironment.production
        let model = SyncModel(defaults: prefs, environment: environment, scope: suite) {}
        model.enable(true)
        while model.running { await Task.yield() }
        let on = try #require(prefs.data(forKey: "protected." + environment.consentKey))
        model.enable(false)
        prefs.set(on, forKey: "protected." + environment.consentKey)
        #expect(!SyncModel(defaults: prefs, environment: environment, scope: suite) {}.enabled)
        prefs.removeObject(forKey: "protected." + environment.consentKey)
        prefs.set(true, forKey: environment.consentKey)
        #expect(!SyncModel(defaults: prefs, environment: environment, scope: suite) {}.enabled)
    }

    /// Uses the development environment’s own names in this test host’s preferences.
    @Test func deletedHistoryIsNotAFirstSync() async throws {
        let environment = SyncEnvironment.development
        let defaults = UserDefaults.standard
        let key = environment.checkpointKey
        func reset() throws {
            defaults.removeObject(forKey: key)
            defaults.removeObject(forKey: environment.dateKey)
            try DecisionReceipt.remove(key)
        }
        try reset()
        defer { #expect(throws: Never.self) { try reset() } }
        let store = LocalStorage(temporary: true, initialSpace: UUID())
        #expect(try await store.syncHistory(for: environment).previous == nil)
        let first = try await SyncCheckpoint.exchange(local: sample, previous: nil, service: Replica())
        try await store.acknowledge(first, in: environment)
        let older = try #require(defaults.data(forKey: key))
        #expect(try await store.syncHistory(for: environment).previous?.revision == first.revision)
        try await store.acknowledge(first, in: environment)
        defaults.set(older, forKey: key)
        await #expect(throws: SyncIssue.invalid) { try await store.syncHistory(for: environment) }
        defaults.removeObject(forKey: key)
        await #expect(throws: SyncIssue.invalid) { try await store.syncHistory(for: environment) }
        // Only the person turning sync on again may begin from nothing.
        let model = SyncModel(defaults: defaults, environment: environment, scope: UUID().uuidString) {}
        model.enable(true)
        while model.running { await Task.yield() }
        model.enable(false)
        defaults.removeObject(forKey: environment.dateKey)
        #expect(try await store.syncHistory(for: environment).previous == nil)
        ProtectedPreference.clear(environment.consentKey, in: defaults)
    }

    @Test func retryLegacyProduction() async throws {
        let suite = "sync-fixture-" + UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        prefs.set(Data([1]), forKey: SyncEnvironment.legacyKey)
        prefs.set(true, forKey: SyncEnvironment.production.consentKey)
        let cloud = Replica()
        let original = sample
        let old = try await SyncCheckpoint.exchange(local: original, previous: nil, service: cloud)
        cloud.payload = nil
        let history = SyncHistory(current: nil, legacy: old)
        #expect(history.previous == nil && history.account == old.account)
        let model = SyncModel(defaults: prefs, scope: suite) {
            _ = try await SyncCheckpoint.exchange(
                local: original, previous: history.previous, service: cloud, boundAccount: history.account)
        }
        #expect(model.enabled && model.last == nil)
        model.refresh()
        while model.running { await Task.yield() }
        #expect(model.last != nil && model.issue == nil)
        #expect(cloud.firstFetch == true && cloud.writes == 2)
        let payload = try #require(cloud.payload)
        let saved = try SyncCheckpoint.decode(payload, account: old.account)
        #expect(saved.revision == 1 && saved.collection == original)
        cloud.payload = nil
        let known = SyncHistory(current: saved, legacy: old)
        #expect(known.previous?.revision == saved.revision)
        await #expect(throws: SyncIssue.missing) {
            try await SyncCheckpoint.exchange(local: original, previous: known.previous, service: cloud)
        }
        #expect(cloud.firstFetch == false && cloud.writes == 2)
    }

    @Test func legacyAccountIsStillRequired() async throws {
        let cloud = Replica()
        let original = sample
        let old = try await SyncCheckpoint.exchange(local: original, previous: nil, service: cloud)
        let history = SyncHistory(current: nil, legacy: old)
        cloud.firstFetch = nil
        cloud.owner = "different"
        await #expect(throws: SyncIssue.account) {
            try await SyncCheckpoint.exchange(
                local: original, previous: history.previous, service: cloud, boundAccount: history.account)
        }
        #expect(cloud.firstFetch == nil && cloud.writes == 1)
        cloud.owner = old.account
        var local = original
        local.profiles[0].bookmarks = [LibraryEntry(address: "https://new.example", title: "New")]
        let merged = try await SyncCheckpoint.exchange(
            local: local, previous: history.previous, service: cloud, boundAccount: history.account)
        #expect(merged.revision == 2 && cloud.writes == 2)
        #expect(merged.collection.profiles[0].bookmarks.count == 2)
    }

    @Test func mergeCost() throws {
        var local = sample
        local.profiles[0].bookmarks = (0..<1000).map {
            LibraryEntry(address: "https://birds.example/\($0)", title: "Field notes")
        }
        var remote = local
        remote.profiles[0].bookmarks[0].title = "Changed"
        let elapsed = try ContinuousClock().measure {
            let result = try local.merging(server: remote, base: local)
            #expect(result == remote)
        }
        Attachment.record(String(describing: elapsed), named: "Merge 1000 saved items")
    }
}
