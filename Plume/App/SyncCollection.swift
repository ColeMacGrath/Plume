import Foundation

/// The only data allowed to cross from ordinary browser storage to CloudKit.
nonisolated struct SyncCollection: Codable, Equatable, Sendable {
    /// Stable identity for the first profile, whose local WebKit identifier differs on each Mac.
    static let primary = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1))
    /// A conservative bound below the CloudKit record limit.
    static let limit = 750_000

    /// A closed destination, independent of the owning Mac's window.
    struct Pin: Codable, Equatable, Identifiable {
        /// Stable identity of the pin.
        let id: UUID
        /// Its HTTPS address.
        let address: String
        /// An explicit user choice, never a page title.
        var customName: String?
        /// A user-selected thumbnail without metadata.
        var artwork: PinArtwork?
    }

    /// Display metadata and deliberately saved items, excluding local grants.
    struct Profile: Codable, Equatable, Identifiable {
        /// The shared profile identity.
        let id: UUID
        /// Its display name.
        var name: String
        /// Its palette choice.
        var tint: SpaceTint
        /// Bookmarks without preview pictures.
        var bookmarks: [LibraryEntry] = []
        /// Closed HTTPS destinations.
        var pins: [Pin] = []

        /// Maps the first profile back to this installation.
        func local(_ initial: UUID, position: Int) -> SpaceDetails {
            SpaceDetails(id: id == SyncCollection.primary ? initial : id, name: name, position: position, tint: tint)
        }
    }

    /// Schema discriminator with no automatic fallback.
    var version = 1
    /// Ordinary spaces only.
    var profiles: [Profile]
    /// Exact host to ordinary space, never an executable or another browser.
    var routes: [String: UUID] = [:]

    /// Rejects the entire collection before saving or applying any of it.
    func validate() throws {
        let owners = Set(profiles.map(\.id))
        guard (1...2).contains(version), owners.contains(Self.primary), routes.count <= 128,
            routes.allSatisfy({ LinkRule.domain($0.key) == $0.key && owners.contains($0.value) }),
            SpaceListing.valid(profiles.map { SpaceListing($0.local(Self.primary, position: 0)) })
        else { throw SyncIssue.invalid }
        var pins = Set<UUID>()
        for profile in profiles {
            try profile.local(Self.primary, position: 0).validate()
            guard profile.pins.count <= 1000,
                Set(profile.bookmarks.map(\.id)).count == profile.bookmarks.count
            else { throw SyncIssue.invalid }
            for item in profile.bookmarks {
                try item.validate()
                guard item.picture == nil else { throw SyncIssue.invalid }
            }
            for pin in profile.pins {
                guard pins.insert(pin.id).inserted, Tab.cleanPinTitle(pin.customName) == pin.customName,
                    let url = URL(string: pin.address, encodingInvalidCharacters: false),
                    url.scheme == "https", !WebKitPage.signInAddress(url), WebAddress(url) != nil
                else { throw SyncIssue.invalid }
            }
        }
    }

    /// Resolves independent offline edits against the last acknowledged collection.
    ///
    /// A deletion wins over a stale edit. If both edited the same property the server wins.
    /// A new Mac keeps the existing account's primary name and order.
    func merging(server: Self, base: Self?) throws -> Self {
        try validate()
        try server.validate()
        try base?.validate()
        var result = server
        let old = Dictionary(uniqueKeysWithValues: (base?.profiles ?? []).map { ($0.id, $0) })
        let local = Dictionary(uniqueKeysWithValues: profiles.map { ($0.id, $0) })
        let remote = Dictionary(uniqueKeysWithValues: server.profiles.map { ($0.id, $0) })
        result.profiles = Self.merged(profiles, server.profiles, base?.profiles ?? [], id: \.id)
        for i in result.profiles.indices {
            let id = result.profiles[i].id
            guard let a = local[id], let b = remote[id] else { continue }
            let previous = old[id]
            var profile = b
            if b.name == previous?.name { profile.name = a.name }
            if b.tint == previous?.tint { profile.tint = a.tint }
            profile.bookmarks = Self.merged(a.bookmarks, b.bookmarks, previous?.bookmarks ?? [], id: \.id)
            profile.pins = Self.merged(a.pins, b.pins, previous?.pins ?? [], id: \.id)
            // A name and an icon can change independently on disconnected Macs.
            let priorPins = Dictionary(uniqueKeysWithValues: (previous?.pins ?? []).map { ($0.id, $0) })
            let localPins = Dictionary(uniqueKeysWithValues: a.pins.map { ($0.id, $0) })
            for index in profile.pins.indices {
                let pin = profile.pins[index]
                guard let prior = priorPins[pin.id], let mine = localPins[pin.id],
                    prior.address == pin.address, mine.address == pin.address
                else { continue }
                if pin.customName == prior.customName { profile.pins[index].customName = mine.customName }
                if pin.artwork == prior.artwork { profile.pins[index].artwork = mine.artwork }
            }
            result.profiles[i] = profile
        }
        var mergedRoutes = server.routes
        let prior = base?.routes ?? [:]
        for key in Set(prior.keys).union(routes.keys) {
            if server.routes[key] == prior[key] || (routes[key] == nil && prior[key] != nil) {
                mergedRoutes[key] = routes[key]
            }
        }
        let spaces = Set(result.profiles.map(\.id))
        result.routes = mergedRoutes.filter { spaces.contains($0.value) }
        try result.validate()
        return result
    }

    private static func merged<Item: Equatable>(
        _ local: [Item], _ remote: [Item], _ base: [Item],
        id: KeyPath<Item, UUID>
    ) -> [Item] {
        let old = Dictionary(uniqueKeysWithValues: base.map { ($0[keyPath: id], $0) })
        let a = Dictionary(uniqueKeysWithValues: local.map { ($0[keyPath: id], $0) })
        let b = Dictionary(uniqueKeysWithValues: remote.map { ($0[keyPath: id], $0) })
        let order = remote.map { $0[keyPath: id] } == base.map { $0[keyPath: id] } ? local + remote : remote + local
        var seen = Set<UUID>()
        return order.compactMap { item -> Item? in
            let key = item[keyPath: id]
            guard seen.insert(key).inserted else { return nil }
            if old[key] != nil && (a[key] == nil || b[key] == nil) { return nil }
            return b[key] == old[key] ? a[key] : b[key]
        }
    }
}

/// A single acknowledged CloudKit revision and its account binding.
nonisolated struct SyncCheckpoint: Codable, Sendable {
    /// Private CloudKit user record name, retained only in protected data.
    let account: String
    /// Monotonically increasing version within the original zone.
    let revision: UInt64
    /// Validated ordinary content.
    let collection: SyncCollection

    /// Checks size before decoding and validates every field afterwards.
    static func decode(_ data: Data, account: String) throws -> Self {
        guard data.count <= SyncCollection.limit else { throw SyncIssue.full }
        let result = try JSONDecoder().decode(Self.self, from: data)
        guard result.account == account, result.revision > 0 else { throw SyncIssue.account }
        try result.collection.validate()
        return result
    }

    /// Performs an optimistic comparison without replaying a failed write.
    ///
    /// An older checkpoint can still bind the account even when the new database has no revision.
    @MainActor static func exchange(
        local: SyncCollection, previous: SyncCheckpoint?, service: any SyncService, boundAccount: String? = nil
    ) async throws -> Self {
        try Task.checkCancellation()
        let user = try await service.account()
        guard !user.isEmpty, previous == nil || previous?.account == user,
            boundAccount == nil || boundAccount == user
        else { throw SyncIssue.account }
        try Task.checkCancellation()
        let data = try await service.fetch(first: previous == nil)
        let (next, bytes) = try await prepare(local: local, previous: previous, data: data, user: user)
        if let bytes {
            try Task.checkCancellation()
            guard try await service.account() == user else { throw SyncIssue.account }
            try Task.checkCancellation()
            try await service.save(bytes)
        }
        return next
    }

    @concurrent private static func prepare(local: SyncCollection, previous: Self?, data: Data?, user: String)
        async throws -> (Self, Data?)
    {
        try Task.checkCancellation()
        let remote = try data.map { try decode($0, account: user) }
        if let previous {
            guard let remote else { throw SyncIssue.missing }
            guard remote.revision >= previous.revision,
                remote.revision != previous.revision || remote.collection == previous.collection
            else { throw SyncIssue.invalid }
        }
        if remote == nil { try local.validate() }
        var merged = try remote.map { try local.merging(server: $0.collection, base: previous?.collection) } ?? local
        // Older clients must pause instead of discarding new fields on their next write.
        if merged.profiles.contains(where: { $0.pins.contains { $0.customName != nil || $0.artwork != nil } }) {
            merged.version = 2
        }
        if let remote, remote.collection == merged { return (remote, nil) }
        let revision = remote?.revision ?? 0
        guard revision < UInt64.max else { throw SyncIssue.invalid }
        let next = Self(account: user, revision: revision + 1, collection: merged)
        let bytes = try JSONEncoder().encode(next)
        guard bytes.count <= SyncCollection.limit else { throw SyncIssue.full }
        return (next, bytes)
    }
}
