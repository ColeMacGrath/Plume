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

/// A single space's encrypted file grants.
///
/// Private windows have no grant store.
@Observable final class HTMLPermissions {
    private let space: UUID
    private let storage: LocalStorage?
    private var loaded = false
    private var loading: Task<[HTMLGrant]?, Never>?
    private let pages = NSHashTable<LocalHTMLPage>.weakObjects()
    /// Saved decisions in this space only.
    private(set) var entries: [HTMLGrant] = []
    /// An unreadable or unsaved decision needs fresh approval.
    private(set) var failed = false
    /// Prevent overlapping encrypted replacements.
    private(set) var saving = false

    /// Uses an ordinary database, or memory in an isolated Debug preview.
    ///
    /// - Parameters:
    ///   - space: The owning profile.
    ///   - storage: The verified local database.
    init(space: UUID, storage: LocalStorage?) {
        self.space = space
        self.storage = storage
    }

    /// Opens the local collection once, without loading any documents.
    func load() async {
        guard !loaded, let storage else { return }
        let job = loading ?? Task { [space] in try? await storage.htmlGrants(space) }
        loading = job
        let result = await job.value
        guard !loaded else { return }
        loading = nil
        loaded = true
        failed = result == nil
        entries = result ?? []
    }

    /// Tracks live documents for immediate revocation.
    ///
    /// - Parameter page: An isolated viewer in this space.
    func observe(_ page: LocalHTMLPage) { pages.add(page) }

    /// Replaces a grant for one location, or forgets it.
    ///
    /// - Parameters:
    ///   - item: A checked grant.
    ///   - remove: Whether this request revokes it.
    func change(_ item: HTMLGrant, remove: Bool = false) async {
        await load()
        guard !saving else { return }
        saving = true
        defer { saving = false }
        var next = entries.filter { $0.path != item.path }
        if !remove { next.append(item) }
        do {
            guard next.count <= 64 else { throw CocoaError(.fileWriteOutOfSpace) }
            try await storage?.saveHTMLGrants(next, in: space)
            let old = entries.filter { $0.path == item.path }
            entries = next
            failed = false
            for page in pages.allObjects where old.contains(where: { $0.id == page.grantID }) {
                page.restrict()
            }
        } catch { failed = true }
    }
}

extension LocalStorage {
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
