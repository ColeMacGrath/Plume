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
        /// A user-selected thumbnail and any available display pixels, without metadata.
        var artwork: PinArtwork?

        // Exactly one optional display representation can accompany the original thumbnail.
        private struct Record: Codable {
            let id: UUID
            let address: String
            let customName: String?
            let artwork: PinArtwork?
            let artworkDetail: Data?
            let packedArtwork: Data?
        }

        /// Writes the compact thumbnail and its optional display pixels together.
        func encode(to encoder: any Encoder) throws {
            try Record(
                id: id, address: address, customName: customName, artwork: artwork,
                artworkDetail: artwork?.detail, packedArtwork: artwork?.packed
            ).encode(to: encoder)
        }
    }

    /// Display metadata and deliberately saved items, excluding local grants.
    struct Profile: Codable, Equatable, Identifiable {
        /// The shared profile identity.
        let id: UUID
        /// Its display name.
        var name: String
        /// Its palette choice.
        var tint: SpaceTint
        /// The mark travels separately so changing color cannot overwrite an offline icon edit.
        var icon: SpaceIcon?
        /// Earlier clients must pause before rewriting a personalized space.
        var needsNewPalette: Bool { tint.needsUpgrade || icon != nil }
        /// Bookmarks without preview pictures.
        var bookmarks: [LibraryEntry] = []
        /// Closed HTTPS destinations.
        var pins: [Pin] = []

        /// Maps the first profile back to this installation.
        func local(_ initial: UUID, position: Int) -> SpaceDetails {
            SpaceDetails(
                id: id == SyncCollection.primary ? initial : id, name: name, position: position, tint: tint, icon: icon)
        }
    }

    /// Schema discriminator with no automatic fallback.
    var version = 1
    /// Ordinary spaces only.
    var profiles: [Profile]
    /// Exact host to ordinary space, never an executable or another browser.
    var routes: [String: UUID] = [:]

    /// Rejects the entire collection before saving or applying any of it.
    /// - Parameter stored: Require the declared format and expansion budget on received or saved data.
    /// - Throws: ``SyncIssue/invalid`` for an unsafe or inconsistent collection, or a validation error for a space.
    func validate(stored: Bool = false) throws {
        let owners = Set(profiles.map(\.id))
        guard (1...4).contains(version), owners.contains(Self.primary), routes.count <= 128,
            routes.allSatisfy({ LinkRule.domain($0.key) == $0.key && owners.contains($0.value) }),
            SpaceListing.valid(profiles.map { SpaceListing($0.local(Self.primary, position: 0)) })
        else { throw SyncIssue.invalid }
        var pins = Set<UUID>()
        var pictures = 0
        for profile in profiles {
            try profile.local(Self.primary, position: 0).validate()
            guard !stored || version >= 4 || !profile.needsNewPalette, profile.pins.count <= 1000,
                Set(profile.bookmarks.map(\.id)).count == profile.bookmarks.count
            else { throw SyncIssue.invalid }
            for item in profile.bookmarks {
                try item.validate()
                guard item.picture == nil else { throw SyncIssue.invalid }
            }
            for pin in profile.pins {
                if stored {
                    if version < 2 && (pin.customName != nil || pin.artwork != nil) { throw SyncIssue.invalid }
                    if pin.artwork?.detail != nil || pin.artwork?.packed != nil {
                        pictures += 1
                        guard version >= 3, pictures <= Self.pictureLimit else { throw SyncIssue.invalid }
                    }
                }
                guard pins.insert(pin.id).inserted, ShortName.clean(pin.customName) == pin.customName,
                    let url = URL(string: pin.address, encodingInvalidCharacters: false),
                    url.scheme == "https", !WebKitPage.signInAddress(url), WebAddress(url) != nil
                else { throw SyncIssue.invalid }
            }
        }
    }

    /// Bound work in the image helper even when many pictures compress to a few bytes each.
    static let pictureLimit = 10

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
            if let previous, b.icon == previous.icon { profile.icon = a.icon }
            profile.bookmarks = Self.merged(a.bookmarks, b.bookmarks, previous?.bookmarks ?? [], id: \.id)
            profile.pins = Self.merged(a.pins, b.pins, previous?.pins ?? [], id: \.id)
            // A name and an icon can change independently on disconnected Macs.
            let priorPins = Dictionary(uniqueKeysWithValues: (previous?.pins ?? []).map { ($0.id, $0) })
            let localPins = Dictionary(uniqueKeysWithValues: a.pins.map { ($0.id, $0) })
            let serverPins = Dictionary(uniqueKeysWithValues: b.pins.map { ($0.id, $0) })
            for index in profile.pins.indices {
                var pin = profile.pins[index]
                guard let mine = localPins[pin.id], let theirs = serverPins[pin.id] else { continue }
                if let prior = priorPins[pin.id], prior.address == theirs.address {
                    // A resolution upgrade alone must not win over an offline edit or reset.
                    let sameImage = PinArtwork.sameChoice(theirs.artwork, prior.artwork)
                    if mine.address == prior.address {
                        if theirs.customName == prior.customName { pin.customName = mine.customName }
                        if sameImage { pin.artwork = mine.artwork }
                    } else if sameImage && theirs.customName == prior.customName {
                        pin = mine
                    }
                }
                pin.artwork = pin.artwork?.preferringDetail(from: theirs.artwork).preferringDetail(from: mine.artwork)
                profile.pins[index] = pin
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

nonisolated extension SyncCollection.Pin {
    /// Accepts legacy thumbnails and rejects malformed or orphaned detail.
    init(from decoder: any Decoder) throws {
        let record = try Record(from: decoder)
        var image = record.artwork
        if record.artworkDetail != nil || record.packedArtwork != nil {
            guard let restored = image?.restoring(detail: record.artworkDetail, packed: record.packedArtwork) else {
                throw SyncIssue.invalid
            }
            image = restored
        }
        self.init(id: record.id, address: record.address, customName: record.customName, artwork: image)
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

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return encoder
    }

    /// Uses the same format for the cloud size check and the local comparison copy.
    /// - Returns: JSON with Base64 data and no optional slash escaping.
    /// - Throws: An encoding error for an invalid record.
    func encoded() throws -> Data {
        try Self.encoder.encode(self)
    }

    // Give all saved items and compact thumbnails priority over optional display pixels.
    private func fittingArtwork() throws -> Self {
        var compact = collection
        var positions: [(Int, Int)] = []
        for i in compact.profiles.indices {
            try Task.checkCancellation()
            for j in compact.profiles[i].pins.indices {
                guard let image = compact.profiles[i].pins[j].artwork, image.detail != nil || image.packed != nil
                else { continue }
                guard let thumbnail = image.compact else { throw SyncIssue.invalid }
                compact.profiles[i].pins[j].artwork = thumbnail
                positions.append((i, j))
            }
        }
        guard !positions.isEmpty else { return self }
        let base = Self(account: account, revision: revision, collection: compact)
        var available = SyncCollection.limit - (try base.encoded().count)
        guard available >= 0 else { throw SyncIssue.full }
        // Use actual encoded costs. A later compressed picture can fit even if an earlier one didn’t.
        let encoder = Self.encoder
        var remaining = SyncCollection.pictureLimit
        for (i, j) in positions {
            try Task.checkCancellation()
            guard remaining > 0, available > 0 else { break }
            let pin = collection.profiles[i].pins[j]
            let cost = try encoder.encode(pin).count - encoder.encode(compact.profiles[i].pins[j]).count
            guard cost > 0 else { throw SyncIssue.invalid }
            guard cost <= available else { continue }
            compact.profiles[i].pins[j].artwork = pin.artwork
            compact.version = max(compact.version, 3)
            available -= cost
            remaining -= 1
        }
        return Self(account: account, revision: revision, collection: compact)
    }

    /// Checks size before decoding and validates every field afterwards.
    static func decode(_ data: Data, account: String) throws -> Self {
        guard data.count <= SyncCollection.limit else { throw SyncIssue.full }
        let result = try JSONDecoder().decode(Self.self, from: data)
        guard result.account == account, result.revision > 0 else { throw SyncIssue.account }
        try result.collection.validate(stored: true)
        return result
    }

    // Only the image helper may open a compressed picture. Reuse identical local copies by pin and space.
    private func expandingPictures(local: SyncCollection) async throws -> Self {
        var result = collection
        for i in result.profiles.indices {
            let profile = local.profiles.first { $0.id == result.profiles[i].id }
            for j in result.profiles[i].pins.indices {
                let pin = result.profiles[i].pins[j]
                guard let image = pin.artwork, image.packed != nil else { continue }
                try Task.checkCancellation()
                if let existing = profile?.pins.first(where: { $0.id == pin.id })?.artwork, existing == image {
                    result.profiles[i].pins[j].artwork = existing
                } else {
                    guard let ready = await image.expanded() else { throw SyncIssue.invalid }
                    result.profiles[i].pins[j].artwork = ready
                }
            }
        }
        return Self(account: account, revision: revision, collection: result)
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
        var remote = try data.map { try decode($0, account: user) }
        if let previous {
            guard let remote else { throw SyncIssue.missing }
            guard remote.revision >= previous.revision,
                remote.collection.version >= previous.collection.version,
                remote.revision != previous.revision || remote.collection == previous.collection
            else { throw SyncIssue.invalid }
        }
        if let received = remote {
            remote = try await received.expandingPictures(local: local)
        } else {
            try local.validate()
        }
        var merged = try remote.map { try local.merging(server: $0.collection, base: previous?.collection) } ?? local
        // Older clients must pause instead of discarding new fields on their next write.
        if merged.profiles.contains(where: \.needsNewPalette) { merged.version = 4 }
        if merged.profiles.contains(where: { $0.pins.contains { $0.customName != nil || $0.artwork != nil } }) {
            merged.version = max(merged.version, 2)
        }
        if let remote, remote.collection == merged { return (remote, nil) }
        let revision = remote?.revision ?? 0
        guard revision < UInt64.max else { throw SyncIssue.invalid }
        let next = try Self(account: user, revision: revision + 1, collection: merged).fittingArtwork()
        if let remote, remote.collection == next.collection { return (remote, nil) }
        let bytes = try next.encoded()
        guard bytes.count <= SyncCollection.limit else { throw SyncIssue.full }
        return (next, bytes)
    }
}
