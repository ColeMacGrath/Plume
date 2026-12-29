import Foundation
import Observation

/// Independent rights for a local document.
///
/// No right implies another.
nonisolated struct HTMLRights: Codable, Equatable, Sendable {
    /// Allows content scripts in the isolated viewer.
    var scripts = false
    /// Allows remote assets, subject to the ordinary proxy rules.
    var network = false
    /// Allows reads below the chosen project folder.
    var assets = false
}

/// One local security-scoped grant, bound to the original path and filesystem identity.
nonisolated struct HTMLGrant: Codable, Identifiable, Sendable {
    /// Revocation identity, scoped to the owning space.
    let id: UUID
    /// The path displayed in Settings.
    let path: String
    /// Whether future HTML files in this project inherit this choice.
    let project: Bool
    /// Explicitly approved capabilities.
    let rights: HTMLRights
    private let bookmark: Data
    private let folderBookmark: Data?
    private let folderPath: String?

    #if os(macOS)
        private static let creation: URL.BookmarkCreationOptions = [
            .withSecurityScope, .securityScopeAllowOnlyReadAccess,
        ]
        private static let resolution: URL.BookmarkResolutionOptions = [
            .withSecurityScope, .withoutUI, .withoutMounting,
        ]
    #else
        // A bookmark carries its own access here, without an option for it.
        private static let creation: URL.BookmarkCreationOptions = []
        private static let resolution: URL.BookmarkResolutionOptions = [.withoutUI, .withoutMounting]
    #endif

    private static func bookmark(_ url: URL) throws -> Data {
        try url.bookmarkData(options: creation, includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    /// Captures only the explicitly approved targets.
    ///
    /// - Parameters:
    ///   - file: The open document.
    ///   - folder: A selected containing folder for a project or shared assets.
    ///   - project: Whether this decision covers descendants.
    ///   - rights: The three independent options.
    /// - Throws: A bookmark or scope error.
    init(file: LocalHTML, folder: URL?, project: Bool, rights: HTMLRights) throws {
        guard !(rights.assets || project) || folder != nil else { throw CocoaError(.fileReadNoPermission) }
        let root = project ? (folder ?? file.url) : file.url
        id = UUID()
        self.project = project
        self.rights = rights
        path = root.standardizedFileURL.path(percentEncoded: false)
        bookmark = try Self.bookmark(root)
        folderBookmark = rights.assets && !project ? try folder.map(Self.bookmark) : nil
        folderPath = folderBookmark == nil ? nil : folder?.standardizedFileURL.path(percentEncoded: false)
    }

    private func resolve(_ data: Data, path: String) throws -> URL {
        var stale = false
        let url = try URL(
            resolvingBookmarkData: data, options: Self.resolution, relativeTo: nil, bookmarkDataIsStale: &stale)
        guard !stale, url.isFileURL, url.standardizedFileURL.path(percentEncoded: false) == path,
            url.resolvingSymlinksInPath().path(percentEncoded: false) == path
        else { throw CocoaError(.fileReadNoPermission) }
        return url
    }

    /// Resolves a grant only when the exact document or a project ancestor still matches.
    ///
    /// - Parameter file: The new open event.
    /// - Returns: The approved folder when assets were granted.
    /// - Throws: A file error on stale or mismatched grants.
    func match(_ file: LocalHTML) throws -> URL? {
        let candidate = file.url.standardizedFileURL.path(percentEncoded: false)
        guard project ? candidate.hasPrefix(path + "/") : candidate == path,
            candidate == file.url.resolvingSymlinksInPath().path(percentEncoded: false)
        else { throw CocoaError(.fileReadNoPermission) }
        let root = try resolve(bookmark, path: path)
        if !rights.assets { return nil }
        if project { return root }
        guard let folderBookmark, let folderPath else { throw CocoaError(.fileReadNoPermission) }
        return try resolve(folderBookmark, path: folderPath)
    }
}

/// Where one space’s file grants are kept.
protocol HTMLGrantStore: Sendable {
    /// Opens the grants of a space, or throws when they can’t be read.
    func htmlGrants(_ space: UUID) async throws -> [HTMLGrant]
    /// Replaces the grants of a space as a whole.
    func saveHTMLGrants(_ grants: [HTMLGrant], in space: UUID) async throws
}

/// A single space's encrypted file grants.
///
/// Private windows have no grant store.
@Observable final class HTMLPermissions {
    /// Why the list on screen isn’t what is saved.
    enum Trouble {
        /// The saved list couldn’t be read. It stays as it is.
        case unread
        /// A new choice wasn’t saved.
        case unsaved
        /// A removed choice is still saved, but never used again.
        case unremoved
    }

    private let space: UUID
    private let storage: (any HTMLGrantStore)?
    private let defaults: UserDefaults
    private var loaded = false
    private var loading: Task<[HTMLGrant]?, Never>?
    /// Grants that count no more, even while a failed write leaves them in the saved list.
    private var refused: Set<UUID> = []
    private var refusedKey: String { Self.refusedKey(space) }
    private let pages = NSHashTable<LocalHTMLPage>.weakObjects()
    /// Saved decisions in this space only, including removed ones that are still saved.
    private(set) var entries: [HTMLGrant] = []
    /// The decisions that a file may use.
    var usable: [HTMLGrant] { entries.filter { !refused.contains($0.id) } }
    /// An unreadable or unsaved decision needs fresh approval.
    private(set) var trouble: Trouble?
    /// Prevent overlapping encrypted replacements.
    private(set) var saving = false

    /// Uses an ordinary database, or memory in an isolated Debug preview.
    ///
    /// - Parameters:
    ///   - space: The owning profile.
    ///   - storage: The verified local database.
    ///   - defaults: Where it remembers a removal that couldn’t be saved.
    init(space: UUID, storage: (any HTMLGrantStore)?, defaults: UserDefaults = .standard) {
        self.space = space
        self.storage = storage
        self.defaults = defaults
    }

    /// The name of the list of removals that wait for storage.
    ///
    /// It holds random numbers, never a path.
    ///
    /// - Parameter space: The owning space.
    /// - Returns: A preference name, cleared with the space.
    static func refusedKey(_ space: UUID) -> String { "html.refused." + space.uuidString }

    /// Whether a removed choice is still saved.
    ///
    /// - Parameter grant: One of ``entries``.
    /// - Returns: True until the removal succeeds. No file uses it meanwhile.
    func isRefused(_ grant: HTMLGrant) -> Bool { refused.contains(grant.id) }

    /// Opens the local collection once, without loading any documents.
    ///
    /// After a failure the next call reads it again.
    func load() async {
        guard !loaded, let storage else { return }
        let job = loading ?? Task { [space] in try? await storage.htmlGrants(space) }
        loading = job
        let result = await job.value
        guard !loaded else { return }
        loading = nil
        guard let result else { return trouble = .unread }
        loaded = true
        entries = result
        let saved = defaults.stringArray(forKey: refusedKey) ?? []
        refused = Set(saved.prefix(64).compactMap(UUID.init)).intersection(result.map(\.id))
        trouble = refused.isEmpty ? nil : .unremoved
    }

    /// Stops using a grant at once, whatever happens to the saved list.
    private func refuse(_ grants: [HTMLGrant]) {
        guard !grants.isEmpty else { return }
        refused.formUnion(grants.map(\.id))
        if storage != nil { defaults.set(refused.map(\.uuidString), forKey: refusedKey) }
        for page in pages.allObjects where grants.contains(where: { $0.id == page.grantID }) { page.restrict() }
    }

    /// Tracks live documents for immediate revocation.
    ///
    /// - Parameter page: An isolated viewer in this space.
    func observe(_ page: LocalHTMLPage) { pages.add(page) }

    /// Replaces a grant for one location, or forgets it.
    ///
    /// An earlier grant for the location ends first. If storage then fails, the file asks again.
    ///
    /// - Parameters:
    ///   - item: A checked grant.
    ///   - remove: Whether this request revokes it.
    func change(_ item: HTMLGrant, remove: Bool = false) async {
        await load()
        // Writing over a list that nobody has read would remove the other choices in it.
        guard !saving, loaded || storage == nil else { return }
        saving = true
        defer { saving = false }
        refuse(entries.filter { $0.path == item.path })
        var next = entries.filter { $0.path != item.path }
        if !remove { next.append(item) }
        do {
            guard next.count <= 64 else { throw CocoaError(.fileWriteOutOfSpace) }
            try await storage?.saveHTMLGrants(next, in: space)
            entries = next
            refused.formIntersection(next.map(\.id))
            if refused.isEmpty {
                defaults.removeObject(forKey: refusedKey)
            } else {
                defaults.set(refused.map(\.uuidString), forKey: refusedKey)
            }
            trouble = refused.isEmpty ? nil : .unremoved
        } catch { trouble = remove ? .unremoved : .unsaved }
    }
}

extension LocalStorage: HTMLGrantStore {
    /// Opens only authenticated per-space grants.
    ///
    /// - Parameter space: The owning space.
    /// - Returns: An empty list on first use.
    /// - Throws: An authentication or format error.
    func htmlGrants(_ space: UUID) throws -> [HTMLGrant] {
        let name = "html.access." + space.uuidString
        guard let data = UserDefaults.standard.data(forKey: name) else { return [] }
        guard data.count <= 1_048_604 else { throw Failure.invalid }
        let bytes = try cipher().open(data, for: name, limit: 1_048_576)
        let entries = try JSONDecoder().decode([HTMLGrant].self, from: bytes)
        guard entries.count <= 64 else { throw Failure.invalid }
        guard try DecisionReceipt.matches(data, key: name) else { return [] }
        return entries
    }

    /// Seals the replacement collection before publishing it locally.
    ///
    /// - Parameters:
    ///   - grants: Checked decisions, excluded from backups and sync.
    ///   - space: The owning space.
    /// - Throws: A storage error for an unavailable key or an oversized collection.
    func saveHTMLGrants(_ grants: [HTMLGrant], in space: UUID) throws {
        let name = "html.access." + space.uuidString
        let bytes = try JSONEncoder().encode(grants)
        guard bytes.count <= 1_048_576 else { throw Failure.invalid }
        let data = try cipher().seal(bytes, for: name)
        try DecisionReceipt.record(data, key: name)
        UserDefaults.standard.set(data, forKey: name)
    }
}
