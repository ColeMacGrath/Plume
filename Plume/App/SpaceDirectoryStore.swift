import Foundation
import SwiftData

extension LocalStorage {
    /// Replaces ordering and display metadata without overwriting concurrent script changes.
    ///
    /// - Parameters:
    ///   - list: The proposed names and colors, in order.
    ///   - removed: An explicitly retired space, if any.
    ///   - windows: The retired profile's verified window identities.
    /// - Throws: A validation, key or save failure.
    func saveDirectory(_ list: [SpaceListing], removing removed: UUID?, windows: [UUID]) throws {
        guard SpaceListing.valid(list), removed == nil || removed != initialOwner else { throw Failure.invalid }
        let key = try cipher()
        let context = try context()
        let rows = try context.fetch(FetchDescriptor<SpaceArchive>())
        var existing: [UUID: SpaceArchive] = [:]
        for row in rows {
            guard existing.updateValue(row, forKey: row.id) == nil else { throw Failure.invalid }
        }
        let ids = Set(list.map(\.id))
        let retired = Set(existing.keys).subtracting(ids)
        guard retired == Set([removed].compactMap { $0 }) else { throw Failure.invalid }
        for (index, entry) in list.enumerated() {
            let current = try existing[entry.id]?.read(key: key)
            var value = SpaceDetails(
                id: entry.id, name: entry.name, position: index, tint: entry.tint,
                blockedScripts: current?.blockedScripts ?? [])
            value.autoplaySites = current?.autoplaySites ?? []
            value.downloadSites = current?.downloadSites ?? []
            value.httpSites = current?.httpSites ?? []
            if current == value { continue }
            let replacement = try SpaceArchive(value, key: key)
            if let old = existing[entry.id] { old.payload = replacement.payload } else { context.insert(replacement) }
        }
        if let removed, let row = existing[removed] {
            for block in try context.fetch(FetchDescriptor<LibraryBlock>(predicate: #Predicate { $0.space == removed }))
            {
                context.delete(block)
            }
            for id in windows {
                let query = FetchDescriptor<TabArchive>(predicate: #Predicate { $0.window == id })
                for tab in try context.fetch(query) {
                    _ = try key.open(tab.payload, for: Self.windowPurpose(id, owner: removed), limit: 16 * 1024 * 1024)
                    context.delete(tab)
                }
            }
            context.delete(row)
        }
        try Task.checkCancellation()
        if context.hasChanges {
            try context.save()
            syncChanged?()
        }
    }

    /// Replaces only one space’s locally authorized HTTP destinations.
    ///
    /// - Parameters:
    ///   - sites: The exact host and port pairs.
    ///   - id: The owning space.
    /// - Throws: A missing profile, validation or storage error.
    func updateHTTP(_ sites: Set<String>, in id: UUID) throws {
        guard var details = try spaces().first(where: { $0.id == id }) else { throw Failure.invalid }
        details.httpSites = sites
        try saveSpace(details)
    }

    /// Updates playback choices without overwriting other site settings.
    ///
    /// - Parameters:
    ///   - sites: Exact HTTPS authorities permitted to autoplay.
    ///   - id: The owning space.
    /// - Throws: A missing profile, validation or save error.
    func updateAutoplay(_ sites: Set<String>, in id: UUID) throws {
        guard var details = try spaces().first(where: { $0.id == id }) else { throw Failure.invalid }
        details.autoplaySites = sites
        try saveSpace(details)
    }

    /// Updates the sites trusted to save files without overwriting other site settings.
    ///
    /// - Parameters:
    ///   - sites: Exact HTTPS authorities that no longer ask before each file.
    ///   - id: The owning space.
    /// - Throws: A missing profile, validation or save error.
    func updateDownloads(_ sites: Set<String>, in id: UUID) throws {
        guard var details = try spaces().first(where: { $0.id == id }) else { throw Failure.invalid }
        details.downloadSites = sites
        try saveSpace(details)
    }

    /// Changes script rules while preserving the latest name, tint and order.
    ///
    /// - Parameters:
    ///   - sites: The exact set of blocked authorities.
    ///   - id: Their owning space.
    /// - Throws: A missing owner or storage error.
    func updateScripts(_ sites: Set<String>, in id: UUID) throws {
        guard var details = try spaces().first(where: { $0.id == id }) else { throw Failure.invalid }
        details.blockedScripts = sites
        try saveSpace(details)
    }
}
