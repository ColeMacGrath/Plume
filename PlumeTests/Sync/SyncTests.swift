import CoreGraphics
import CloudKit
import Foundation
import Testing
@testable import Plume

#if os(macOS)
    import AppKit
#endif

/// Exercises both replicas without an Apple account or live network.
@Suite(.timeLimit(.minutes(1))) @MainActor struct SyncTests {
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

    @Test func personalizedSpacesMergeIndependently() async throws {
        let cloud = Replica()
        let original = sample
        let first = try await SyncCheckpoint.exchange(local: original, previous: nil, service: cloud)
        #expect(first.collection.version == 1)
        var desktop = original
        desktop.profiles[0].tint = SpaceTint(red: 0.25, green: 0.75, blue: 1)
        let left = try await SyncCheckpoint.exchange(local: desktop, previous: first, service: cloud)
        #expect(left.collection.version == 4)
        var phone = original
        phone.profiles[0].icon = SpaceIcon(rawValue: "👩🏽‍🚀")
        let right = try await SyncCheckpoint.exchange(local: phone, previous: first, service: cloud)
        let result = try await SyncCheckpoint.exchange(local: desktop, previous: left, service: cloud)
        #expect(result.collection == right.collection)
        let id = UUID()
        let local = result.collection.profiles[0].local(id, position: 0)
        #expect(local.id == id && local.icon?.emoji == "👩🏽‍🚀")
        #expect(local.tint.rawValue == "#40bfff")
        var reset = result.collection
        reset.profiles[0].icon = nil
        reset.profiles[0].tint = .lagoon
        let cleared = try await SyncCheckpoint.exchange(local: reset, previous: result, service: cloud)
        #expect(cleared.collection.version == 4 && cleared.collection.profiles[0].icon == nil)
        var invalid = right.collection
        invalid.version = 3
        #expect(throws: SyncIssue.self) { try invalid.validate(stored: true) }
        invalid.version = 5
        #expect(throws: SyncIssue.self) { try invalid.validate() }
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
        try await store.updateDownloads(["files.example"], in: id)
        try await store.updateScripts(["blocked.example"], in: id)
        try await store.append(
            [LibraryEntry(address: "https://history.example/", title: "Visit")], to: .history, in: id)
        try await store.append(
            [LibraryEntry(address: "https://saved.example/", title: "Saved", picture: Data([1, 2]))], to: .bookmarks,
            in: id)
        let stored = try await store.sharedItems(initial: id)
        let data = String(decoding: try JSONEncoder().encode(stored), as: UTF8.self)
        #expect(
            !data.contains("history.example") && !data.contains("private.example") && !data.contains("blocked.example")
                && !data.contains("files.example"))
        #expect(stored.first?.bookmarks.count == 1)
        #expect(stored.first?.bookmarks.first?.picture == nil)
        var edited = stored
        edited[0].name = "Local"
        edited[0].bookmarks.removeAll()
        try await store.installShared(initial: id, previous: stored, next: edited)
        #expect(try await store.sharedItems(initial: id) == edited)
        let space = try #require(try await store.spaces().first)
        #expect(space.autoplaySites == ["private.example"])
        #expect(space.downloadSites == ["files.example"])
        #expect(space.blockedScripts == ["blocked.example"])
        await #expect(throws: SyncIssue.self) {
            try await store.installShared(initial: id, previous: stored, next: stored)
        }
    }

    #if os(macOS)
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
            #expect(icon.image.width == 192 && icon.image.height == 192)
            let packed = try #require(icon.packed)
            #expect(packed.count <= 50_176 && icon.detail == nil)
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
            #expect(result.collection.version == 3 && pin.artwork?.image.width == 192)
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
            #expect(tabs.showPins([item]))
            #expect(tabs.customize(item, name: " Garden ", artwork: icon))
            #expect(!tabs.customize(item, name: "Overwrite", artwork: nil))
            #expect(tabs.retainPinsOnClose())
            let data = try JSONEncoder().encode(SavedTabs(tabs.session, includingIcons: true))
            let saved = try #require(try SavedTabs.restore(data).tabs.first)
            #expect(saved.artwork?.packed == packed)
            #expect(await saved.artwork?.expanded()?.image.width == 192)
            let many = (0..<12).map { _ in
                Tab(address: address, pinned: true, artwork: icon, state: .closed)
            }
            let session = TabSession(tabs: many, selection: nil)
            let restored = try SavedTabs.restore(JSONEncoder().encode(SavedTabs(session, includingIcons: true)))
            #expect(
                restored.tabs.compactMap { $0.artwork?.resolution } == Array(repeating: 192, count: 10) + [32, 32])
            for tab in restored.tabs.prefix(10) {
                #expect(await tab.artwork?.expanded()?.image.width == 192)
            }
            #expect(saved.pinCaption == "Garden" && saved.artwork == icon && saved.state == .closed)
            let backup = try JSONEncoder().encode(SavedTabs(tabs.session))
            let exported = try #require(try SavedTabs.restore(backup).tabs.first)
            #expect(exported.customName == nil && exported.artwork == nil)
            tabs.select(item.id)
            #expect(tabs.showPins([item]))
            #expect(tabs.selected?.pinCaption == "Birds" && tabs.selected?.artwork == nil)
            #expect(tabs.selected?.state == .open)
        }
    #endif

    /// An older device's 32-pixel pin, with no file or website access.
    private func compactIcon() throws -> PinArtwork {
        try JSONDecoder().decode(PinArtwork.self, from: JSONEncoder().encode(Data(repeating: 255, count: 32 * 32 * 4)))
    }

    @Test func `A large custom pin survives compression and replaces the same older picture`() async throws {
        let cloud = Replica()
        let compact = try compactIcon()
        let pixels = Data(repeating: 255, count: 192 * 192 * 4)
        let packed = try (pixels as NSData).compressed(using: .lzfse) as Data
        let large = try #require(compact.restoring(detail: nil, packed: packed))
        let ready = try #require(await large.expanded())
        let legacy = compact.restoringDetail(Data(repeating: 255, count: 112 * 112 * 4))
        var local = sample
        local.profiles[0].pins[0].artwork = legacy
        let original = try await SyncCheckpoint.exchange(local: local, previous: nil, service: cloud)
        local.profiles[0].pins[0].artwork = ready
        let uploaded = try await SyncCheckpoint.exchange(local: local, previous: original, service: cloud)
        let received = try await SyncCheckpoint.exchange(
            local: original.collection, previous: original, service: cloud)
        let image = try #require(received.collection.profiles[0].pins[0].artwork)
        #expect(image.image.width == 192 && image.packed == packed)
        #expect(received.revision == uploaded.revision && cloud.writes == 2)
        #expect(image.preferringDetail(from: legacy) == ready)
        #expect(legacy.preferringDetail(from: image) == ready)

        // Fitting detailed artwork must never lower the version needed by a space icon.
        var marked = received.collection
        let leaf = try #require(SpaceIcon(rawValue: "leaf.fill"))
        marked.profiles[0].icon = leaf
        let personalized = try await SyncCheckpoint.exchange(local: marked, previous: nil, service: Replica())
        #expect(personalized.collection.version == 4)
        #expect(personalized.collection.profiles[0].pins[0].artwork?.packed == packed)
        try personalized.collection.validate(stored: true)

        // Small compressed inputs must not buy an unbounded number of decoded images.
        var crowded = received.collection
        crowded.profiles[0].pins = (0..<11).map {
            .init(id: UUID(), address: "https://birds.example/\($0)", artwork: ready)
        }
        #expect(throws: SyncIssue.invalid) { try crowded.validate(stored: true) }
        let capped = try await SyncCheckpoint.exchange(local: crowded, previous: nil, service: Replica())
        #expect(capped.collection.profiles[0].pins.compactMap { $0.artwork?.packed }.count == 10)
        #expect(capped.collection.profiles[0].pins.last?.artwork?.resolution == 32)

        var invalid = received.collection
        invalid.profiles[0].pins[0].artwork = compact.restoring(detail: nil, packed: Data([1]))
        cloud.payload = try SyncCheckpoint(
            account: received.account, revision: received.revision + 1, collection: invalid
        ).encoded()
        await #expect(throws: SyncIssue.invalid) {
            try await SyncCheckpoint.exchange(local: local, previous: received, service: cloud)
        }
        #expect(cloud.writes == 2)
    }

    @Test("A synced pin gains the original pixels without opening its page") func sharperPins() async throws {
        let cloud = Replica()
        let compact = try compactIcon()
        let pixels = Data(repeating: 255, count: 112 * 112 * 4)
        var local = sample
        local.profiles[0].pins[0].artwork = compact
        let old = try await SyncCheckpoint.exchange(local: local, previous: nil, service: cloud)

        // Only the original device still has the detail. A new sync should repair the old record.
        local.profiles[0].pins[0].artwork = compact.restoringDetail(pixels)
        let upgraded = try await SyncCheckpoint.exchange(local: local, previous: old, service: cloud)
        #expect(upgraded.revision == old.revision + 1)
        #expect(old.collection.version == 2 && upgraded.collection.version == 3)
        let received = try await SyncCheckpoint.exchange(local: old.collection, previous: old, service: cloud)
        let pin = received.collection.profiles[0].pins[0]
        #expect(pin.artwork?.detail == pixels)
        #expect(pin.artwork?.image.width == 112)
        #expect(cloud.writes == 2)

        let tabs = TabsModel(store: FakeTabStore(), usesStartPage: true) { _ in FakeTabPage() }
        await tabs.restore(UUID())
        defer { tabs.shutdown() }
        let address = try #require(Tab.pinDestination(pin.address))
        var item = Tab(id: pin.id, address: address, pinned: true, artwork: compact, state: .closed)
        #expect(tabs.showPins([item]))
        item.artwork = pin.artwork
        #expect(tabs.showPins([item]))
        let restored = try SavedTabs.restore(JSONEncoder().encode(SavedTabs(tabs.session, includingIcons: true)))
        #expect(restored.tabs.first?.state == .closed)
        #expect(restored.tabs.first?.artwork?.image.width == 112)
        item.artwork = compact
        let coast = try #require(Tab.pinDestination("coast.example"))
        item.address = coast
        #expect(tabs.showPins([item]))
        #expect(tabs.session.tabs.first?.artwork?.detail == pixels)
        item.artwork = try JSONDecoder().decode(PinArtwork.self, from: JSONEncoder().encode(Data(count: 32 * 32 * 4)))
        #expect(tabs.showPins([item]))
        #expect(tabs.session.tabs.first?.artwork?.image.width == 32)

        // A higher revision cannot downgrade the format. The same revision cannot change the picture.
        let current = cloud.payload
        cloud.payload = try SyncCheckpoint(
            account: old.account, revision: upgraded.revision + 1, collection: old.collection
        ).encoded()
        await #expect(throws: SyncIssue.invalid) {
            try await SyncCheckpoint.exchange(local: local, previous: upgraded, service: cloud)
        }
        var changed = old.collection
        changed.version = 3
        cloud.payload = try SyncCheckpoint(
            account: old.account, revision: upgraded.revision, collection: changed
        )
        .encoded()
        await #expect(throws: SyncIssue.invalid) {
            try await SyncCheckpoint.exchange(local: local, previous: upgraded, service: cloud)
        }
        cloud.payload = current

        // An older device has no display plane and may edit the name or clear the image.
        var edited = old.collection
        edited.profiles[0].pins[0].customName = "Coast"
        let renamed = try await SyncCheckpoint.exchange(local: edited, previous: old, service: cloud)
        #expect(renamed.collection.profiles[0].pins[0].artwork?.detail == pixels)
        #expect(renamed.collection.profiles[0].pins[0].customName == "Coast")
        edited.profiles[0].pins[0].artwork = nil
        let reset = try await SyncCheckpoint.exchange(local: edited, previous: old, service: cloud)
        #expect(reset.collection.profiles[0].pins[0].artwork == nil)
    }

    @Test func `An existing window accepts sharper pixels only for its matching pin`() async throws {
        let id = UUID(), window = UUID(), key = "test-icons-" + UUID().uuidString
        defer { UserDefaults.standard.removeObject(forKey: key) }
        let store = LocalStorage(temporary: true, initialSpace: id)
        let root = space(store, id, windows: [window], key: key)
        let address = try #require(Tab.pinDestination("birds.example"))
        let compact = try compactIcon()
        let first = Tab(address: address, pinned: true, artwork: compact, state: .closed)
        let second = Tab(address: address, pinned: true, artwork: compact, state: .closed)
        try await root.windowStore.save(TabSession(tabs: [first, second], selection: nil), for: window)
        let old = try await root.syncedPins()
        var pins = old
        pins[0].artwork = compact.restoringDetail(Data(repeating: 255, count: 112 * 112 * 4))
        try await root.receivePins(pins, replacing: old)
        let result = try #require(await root.windowStore.load(window))
        #expect(result.tabs.map { $0.artwork?.image.width } == [112, 32])
        #expect(result.selection == nil)
        await #expect(throws: SyncIssue.busy) { try await root.receivePins([], replacing: old) }
    }

    @Test func `Large collections keep every pin and fit detail without repeat uploads`() async throws {
        let cloud = Replica()
        let sharp = try compactIcon().restoringDetail(Data(repeating: 255, count: 112 * 112 * 4))
        var local = sample
        local.profiles[0].pins = (0..<12).map {
            .init(id: UUID(), address: "https://birds.example/\($0)", artwork: sharp)
        }
        let saved = try await SyncCheckpoint.exchange(local: local, previous: nil, service: cloud)
        let bytes = try #require(cloud.payload)
        #expect(bytes.count <= SyncCollection.limit)
        let received = try SyncCheckpoint.decode(bytes, account: cloud.owner)
        #expect(received.collection == saved.collection)
        let pins = received.collection.profiles[0].pins
        #expect(pins.map(\.id) == local.profiles[0].pins.map(\.id))
        #expect(pins.map { $0.artwork?.image.width } == Array(repeating: 112, count: 10) + [32, 32])
        let again = try await SyncCheckpoint.exchange(local: local, previous: saved, service: cloud)
        #expect(again.revision == saved.revision && cloud.writes == 1)
    }

    @Test func `Sync rejects incomplete detail and detail without a thumbnail`() throws {
        let compact = try compactIcon()
        #expect(compact.restoring(detail: nil, packed: Data()) == nil)
        #expect(compact.restoring(detail: nil, packed: Data(count: 50_177)) == nil)
        #expect(compact.restoring(detail: Data(count: 50_176), packed: Data([1])) == nil)
        for image in [compact, nil] {
            var pin = sample.profiles[0].pins[0]
            pin.artwork = image
            let data = try JSONEncoder().encode(pin)
            var fields = try #require(JSONSerialization.jsonObject(with: data) as? [String: String])
            fields["artworkDetail"] = Data(count: image == nil ? 112 * 112 * 4 : 1).base64EncodedString()
            let invalid = try JSONEncoder().encode(fields)
            #expect(throws: SyncIssue.invalid) { try JSONDecoder().decode(SyncCollection.Pin.self, from: invalid) }
        }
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
        #expect(!secret.showPins([item]))
        #expect(!secret.customize(item, name: "Temporary", artwork: nil))
        #expect(tabs.showPins([item]))
        #expect(tabs.session.tabs.first == item)
        #expect(tabs.selected?.id == initial)
        #expect(tabs.showPins([]))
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
        try await settle { !model.running }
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

    /// A wrong answer would use the consent and the checkpoint of another database.
    @Test func `Only a clear profile names a database`() {
        func profile(_ rights: String, head: String = "0\u{1}signed", tail: String = "tail") -> Data {
            Data(
                (head + "<?xml version=\"1.0\"?><plist version=\"1.0\"><dict><key>Entitlements</key><dict>" + rights
                    + "</dict></dict></plist>" + tail).utf8)
        }
        func push(_ name: String) -> String { "<key>aps-environment</key><string>\(name)</string>" }
        let databases = "<key>com.apple.developer.icloud-container-environment</key>"
        let both = "<array><string>Development</string><string>Production</string></array>"
        #expect(SyncEnvironment.named(in: profile(push("development"))) == .development)
        #expect(SyncEnvironment.named(in: profile(push("production"))) == .production)
        #expect(SyncEnvironment.named(in: profile(push("development") + databases + both)) == .development)
        #expect(
            SyncEnvironment.named(in: profile(push("production") + databases + "<string>Production</string>"))
                == .production)
        for unclear in [
            "", push("sandbox"), push("Production"), "<key>aps-environment</key><true/>",
            push("production") + databases + "<string>Development</string>",
            push("development") + databases + "<array><string>Production</string></array>",
            push("production") + databases + "<true/>", databases + both,
        ] {
            #expect(SyncEnvironment.named(in: profile(unclear)) == nil, "\(unclear)")
        }
        #expect(SyncEnvironment.named(in: Data("bplist00".utf8)) == nil)
        #expect(SyncEnvironment.named(in: Data("</plist><plist".utf8)) == nil)
        #expect(SyncEnvironment.named(in: Data(count: 1_048_576)) == nil)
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
        // Sync starts on, but nothing leaves before the person has read the notice.
        #expect(app.enabled && app.needsNotice && app.last == nil)
        app.refresh()
        app.changed()
        #expect(!app.running && runs == 0)
        app.confirm()
        try await settle { !app.running }
        #expect(runs == 1 && app.last != nil && app.enabled && !app.needsNotice)
        let dev = SyncModel(defaults: prefs, environment: .development, scope: suite) {}
        let same = SyncModel(defaults: prefs, environment: .production, scope: suite) {}
        #expect(dev.needsNotice && dev.last == nil)
        #expect(same.enabled && !same.needsNotice && same.last != nil)
        #expect(prefs.data(forKey: SyncEnvironment.legacyKey) == Data([1]))
    }

    /// Nothing outside Plume can turn sync on, or make it start over by deleting what it remembers.
    @Test func consentAndHistoryNeedPlume() async throws {
        let suite = "sync-fixture-" + UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let environment = SyncEnvironment.production
        let model = SyncModel(defaults: prefs, environment: environment, scope: suite) {}
        model.confirm()
        try await settle { !model.running }
        let on = try #require(prefs.data(forKey: "protected." + environment.consentKey))
        model.enable(false)
        prefs.set(on, forKey: "protected." + environment.consentKey)
        func expectOff() {
            let model = SyncModel(defaults: prefs, environment: environment, scope: suite) {}
            #expect(!model.enabled && !model.needsNotice)
        }
        expectOff()
        // A deleted choice is not a new installation.
        prefs.removeObject(forKey: "protected." + environment.consentKey)
        expectOff()
        prefs.set(true, forKey: environment.consentKey)
        expectOff()
    }

    /// The answer to the notice, or leaving without one, decides what the next launch does.
    @Test func `The notice returns until it is answered and the answer stays`() async throws {
        let suite = "sync-fixture-" + UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        var runs = 0
        func launch() -> SyncModel { SyncModel(defaults: prefs, scope: suite) { runs += 1 } }
        #expect(launch().needsNotice)
        let unanswered = launch()
        #expect(unanswered.enabled && unanswered.needsNotice)
        unanswered.enable(false)
        let off = launch()
        off.refresh()
        #expect(!off.enabled && !off.needsNotice && !off.running && runs == 0)
        off.enable(true)
        try await settle { !off.running }
        let on = launch()
        #expect(on.enabled && !on.needsNotice && runs == 1)
        // A build without a database has nothing to say.
        let unsigned = SyncModel(defaults: prefs, scope: suite + "unsigned")
        #expect(!unsigned.available && !unsigned.enabled && !unsigned.needsNotice)
    }

    @Test func `Only one window shows the notice, and it keeps it until the answer`() throws {
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let model = SyncModel(defaults: defaults, scope: name) {}
        let first = UUID()
        let second = UUID()
        try #require(model.needsNotice && model.noticeWindow == nil)
        model.claimNotice(for: first)
        model.claimNotice(for: second)
        #expect(model.noticeWindow == first)
        model.releaseNotice(from: second)
        #expect(model.noticeWindow == first)
        // Closing the window that asks lets another one ask.
        model.releaseNotice(from: first)
        model.claimNotice(for: second)
        #expect(model.noticeWindow == second)
        model.enable(false)
        defer { try? DecisionReceipt.remove("switch." + SyncEnvironment.production.consentKey + name) }
        model.releaseNotice(from: second)
        model.claimNotice(for: first)
        #expect(!model.needsNotice && model.noticeWindow == nil)
    }

    /// Someone who chose before sync started on keeps that choice and sees no notice.
    @Test(arguments: [true, false])
    func `A choice from an earlier version is kept`(choice: Bool) throws {
        let suite = "sync-fixture-" + UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        prefs.set(choice, forKey: SyncEnvironment.production.consentKey)
        for _ in 0..<2 {
            let model = SyncModel(defaults: prefs, scope: suite) {}
            #expect(model.enabled == choice && !model.needsNotice)
        }
        // The plain value counted once. Changing it afterwards does nothing.
        prefs.set(!choice, forKey: SyncEnvironment.production.consentKey)
        #expect(SyncModel(defaults: prefs, scope: suite) {}.enabled == choice)
    }

    #if !PLUME_STORE
        /// The kill switch and proxy rules hold sync back even after the person agreed.
        @Test func `Agreeing to the notice sends nothing past the kill switch`() async throws {
            let suite = "sync-fixture-" + UUID().uuidString
            let prefs = try #require(UserDefaults(suiteName: suite))
            defer { prefs.removePersistentDomain(forName: suite) }
            var blocked = ProxyConfigurationSet.empty
            blocked.manualKillSwitch = true
            let proxy = ProxyController(initial: blocked)
            var runs = 0
            let model = SyncModel(defaults: prefs, scope: suite) { runs += 1 }
            model.observeRouting(proxy)
            #expect(model.pausedForProxy)
            model.confirm()
            model.refresh()
            #expect(!model.running && runs == 0 && model.enabled && !model.needsNotice)
        }
    #endif

    /// Uses the development environment’s own names in this test host’s preferences.
    @Test func deletedHistoryIsNotAFirstSync() async throws {
        let environment = SyncEnvironment.development
        let defaults = UserDefaults.standard
        let key = environment.checkpointKey
        func reset() throws {
            try DurableRecord.remove(key)
            defaults.removeObject(forKey: environment.dateKey)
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
        // A power cut can leave the older value in the preferences. The committed copy replaces it.
        let latest = try #require(defaults.data(forKey: key))
        for value in [older, nil] {
            defaults.set(value, forKey: key)
            #expect(try await store.syncHistory(for: environment).previous?.revision == first.revision)
            #expect(defaults.data(forKey: key) == latest)
        }
        // Without that copy, neither an older history nor a missing one may stand in for the last sync.
        try FileManager.default.removeItem(at: URL.applicationSupportDirectory.appending(path: "Committed/" + key))
        for value in [older, nil] {
            defaults.set(value, forKey: key)
            await #expect(throws: SyncIssue.invalid) { try await store.syncHistory(for: environment) }
        }
        // Only the person turning sync on again may begin from nothing.
        let model = SyncModel(defaults: defaults, environment: environment, scope: UUID().uuidString) {}
        model.confirm()
        try await settle { !model.running }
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
        try await settle { !model.running }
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

    /// A space with saved windows whose identity matches its encrypted storage, as in a release build.
    private func space(_ store: LocalStorage, _ id: UUID, windows: [UUID], key: String) -> WindowSessions {
        UserDefaults.standard.set(windows.map(\.uuidString), forKey: key)
        return WindowSessions(key: key, store: store, secondary: id)
    }

    private func forgetCheckpoint(_ key: String) {
        try? DurableRecord.remove(SyncEnvironment.production.checkpointKey)
        UserDefaults.standard.removeObject(forKey: key)
    }

    /// Looking at a space without opening a page once kept sync from ever reaching iCloud.
    ///
    /// One test covers all steps, because every sync of this process shares one checkpoint.
    @Test func `Saved windows take part in sync, with tabs or without`() async throws {
        let id = UUID(), key = "test-sync-" + UUID().uuidString
        forgetCheckpoint(key)
        defer { forgetCheckpoint(key) }
        let store = LocalStorage(temporary: true, initialSpace: id)
        let untouched = UUID(), used = UUID(), cloud = Replica()
        let root = space(store, id, windows: [used, untouched], key: key)
        try await root.directory.synchronize(using: cloud, environment: .production)
        #expect(cloud.writes == 1)

        // Another device adds a pin while a closed window here still has an open page.
        let page = Tab(address: AddressInput.destination("nests.example"))
        try await root.windowStore.save(TabSession(tabs: [page], selection: page.id), for: used)
        var saved = try SyncCheckpoint.decode(try #require(cloud.payload), account: cloud.owner)
        var other = saved.collection
        other.profiles[0].pins = [.init(id: UUID(), address: "https://tides.example/")]
        saved = SyncCheckpoint(account: saved.account, revision: saved.revision + 1, collection: other)
        cloud.payload = try JSONEncoder().encode(saved)
        try await root.directory.synchronize(using: cloud, environment: .production)
        let merged = try #require(await root.windowStore.load(used))
        #expect(merged.tabs.map { $0.address?.authority } == ["tides.example", "nests.example"])
        #expect(merged.tabs.map(\.pinned) == [true, false] && merged.selection == page.id)

        // Tabs that disappeared from storage are no reason to delete the pins of every device.
        try await root.windowStore.save(TabSession(tabs: [], selection: nil), for: used)
        let writes = cloud.writes
        await #expect(throws: SyncIssue.invalid) {
            try await root.directory.synchronize(using: cloud, environment: .production)
        }
        #expect(cloud.writes == writes)

        // The pause ends with the next saved page, so a person who removed the last pin is not stuck.
        try await root.windowStore.save(TabSession(tabs: [page], selection: page.id), for: used)
        try await root.directory.synchronize(using: cloud, environment: .production)
        let last = try SyncCheckpoint.decode(try #require(cloud.payload), account: cloud.owner)
        #expect(last.collection.profiles[0].pins.isEmpty)
        forgetCheckpoint(key)
        try await checkOpenWindows()
        for value in [nil, [String](), ["damaged"], 7] as [Any?] {
            for keepsWindow in [true, false] { try await checkLostList(value, keepsWindow: keepsWindow) }
        }
    }

    /// A secondary space whose list of windows disappeared never deletes its pins from the other devices.
    private func checkLostList(_ value: Any?, keepsWindow: Bool) async throws {
        let id = UUID(), other = UUID(), key = "test-sync-" + UUID().uuidString
        let list = "spaceWindows." + other.uuidString
        forgetCheckpoint(key)
        defer {
            forgetCheckpoint(key)
            UserDefaults.standard.removeObject(forKey: list)
        }
        let store = LocalStorage(temporary: true, initialSpace: id)
        try await store.saveSpace(SpaceDetails(id: other, name: "Work", position: 1))
        let cloud = Replica(), window = UUID()
        let pin = Tab(address: AddressInput.destination("tides.example"), pinned: true, state: .closed)
        try await store.writeWindow(TabSession(tabs: [pin], selection: nil), window: window, owner: other)
        UserDefaults.standard.set([window.uuidString, WindowRegistry.shared], forKey: list)
        let first = space(store, id, windows: [], key: key)
        try await first.directory.synchronize(using: cloud, environment: .production)
        #expect(first.directory.loaded)
        func pins() throws -> [UUID] {
            try SyncCheckpoint.decode(try #require(cloud.payload), account: cloud.owner).collection.profiles[1].pins
                .map(\.id)
        }
        try #require(try pins() == [pin.id])
        let writes = cloud.writes

        UserDefaults.standard.set(value, forKey: list)
        if !keepsWindow {
            try await store.writeWindow(TabSession(tabs: [], selection: nil), window: window, owner: other)
        }
        let next = WindowSessions(key: key, store: store, secondary: id)
        try await next.directory.synchronize(using: cloud, environment: .production)
        #expect(next.directory.loaded)
        #expect(try pins() == [pin.id] && cloud.writes == writes)
        let found = WindowRegistry(saved: UserDefaults.standard.object(forKey: list))
        #expect(!found.isLost && found.available.count == 1)
        let own = try await store.readWindow(try #require(found.available.first), owner: other)
        #expect(own?.closedPins.map(\.id) == [pin.id])

        // A person who removes the last pin still removes it everywhere.
        for id in found.available {
            try await store.writeWindow(TabSession(tabs: [], selection: nil), window: id, owner: other)
        }
        UserDefaults.standard.set([WindowRegistry.shared], forKey: list)
        let last = WindowSessions(key: key, store: store, secondary: id)
        try await last.directory.synchronize(using: cloud, environment: .production)
        #expect(last.directory.loaded)
        #expect(try pins().isEmpty && cloud.writes == writes + 1)
    }

    /// Every open window sends and receives the same pins, and iCloud gets each of them once.
    private func checkOpenWindows() async throws {
        let id = UUID(), key = "test-sync-" + UUID().uuidString
        defer { forgetCheckpoint(key) }
        let store = LocalStorage(temporary: true, initialSpace: id)
        let cloud = Replica(), root = space(store, id, windows: [], key: key)
        var windows: [TabsModel] = []
        defer { for tabs in windows { tabs.shutdown() } }
        for _ in 0..<3 {
            let tabs = TabsModel(store: root.windowStore, usesStartPage: true) { _ in FakeTabPage() }
            await root.restore(tabs, as: root.attach(nil, tabs: tabs), fresh: true)
            windows.append(tabs)
        }
        func sync() async throws { try await root.directory.synchronize(using: cloud, environment: .production) }
        func sites() -> [[String?]] {
            windows.map { $0.session.tabs.filter(\.pinned).map { $0.savedAddress?.authority } }
        }
        let birds = try #require(AddressInput.destination("birds.example"))
        try #require(windows[1].visitFromStart(birds))
        windows[1].current?.navigation.location = .web(birds, secure: true)
        windows[1].togglePin()
        let own = try #require(windows[1].selected?.id)
        // This one never leaves the device, but every window here shows it.
        let login = try #require(AddressInput.destination("nests.example/login"))
        try #require(windows[0].visitFromStart(login))
        windows[0].current?.navigation.location = .web(login, secure: true)
        windows[0].togglePin()
        try await sync()
        var saved = try SyncCheckpoint.decode(try #require(cloud.payload), account: cloud.owner)
        try #require(saved.collection.profiles[0].pins.map(\.id) == [own])

        // Another device adds a pin and renames the first one.
        var other = saved.collection
        other.profiles[0].pins[0].customName = "Birds at home"
        other.profiles[0].pins.append(.init(id: UUID(), address: "https://tides.example/"))
        other.version = 2
        saved = SyncCheckpoint(account: saved.account, revision: saved.revision + 1, collection: other)
        cloud.payload = try JSONEncoder().encode(saved)
        try await sync()
        #expect(sites() == Array(repeating: ["birds.example", "tides.example", "nests.example"], count: 3))
        #expect(windows.allSatisfy { $0.session.tabs.first { $0.id == own }?.customName == "Birds at home" })
        #expect(windows[1].selected?.id == own && windows[1].selected?.state == .open)

        // Removing it in a window that didn’t make it removes it everywhere.
        windows[2].togglePin(own)
        let writes = cloud.writes
        try await sync()
        #expect(cloud.writes == writes + 1)
        saved = try SyncCheckpoint.decode(try #require(cloud.payload), account: cloud.owner)
        #expect(saved.collection.profiles[0].pins.map(\.address) == ["https://tides.example/"])
        #expect(sites() == Array(repeating: ["tides.example", "nests.example"], count: 3))
        #expect(windows[1].selected?.id == own && windows[1].selected?.pinned == false)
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
