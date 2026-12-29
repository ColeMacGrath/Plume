import Foundation
import Observation

/// Site rules shared by an ordinary space or one private window.
@Observable final class ScriptPolicy {
    /// All restrictions, including blocks that could not yet be saved.
    var restricted: Set<String> { blocked.union(unsavedBlocks) }
    #if !PLUME_STORE
        /// Live pages sharing the policy, without retaining a tab or its storage.
        @ObservationIgnored let chromiumPages = NSHashTable<ChromiumPage>.weakObjects()
    #endif
    /// Live WebKit pages whose current document may have received a playback exception.
    @ObservationIgnored let webKitPages = NSHashTable<WebKitPage>.weakObjects()

    private func updateChromium() {
        #if !PLUME_STORE
            // One page speaks for its whole profile, but a space can have a saved and a temporary one at the same time.
            var profiles: [ChromiumContext] = []
            for page in chromiumPages.allObjects where page.receivesScripts && !profiles.contains(page.context) {
                profiles.append(page.context)
                page.updateScripts()
            }
        #endif
    }

    /// The sites here that may save files without a question.
    let downloads: DownloadTrust
    private var blocked = Set<String>()
    private var changed = Set<String>()
    /// A new identity after each tighter rule, including a block that failed to save.
    @ObservationIgnored private(set) var frameRevision = UUID()
    private let read: () async throws -> (Set<String>, Set<String>)
    private let saveAutoplay: (Set<String>) async throws -> Void
    /// Local playback exceptions for review in the current space.
    private(set) var autoplay = Set<String>()
    /// The site whose playback preference could not be saved.
    private(set) var playbackFailure: String?
    private let write: (Set<String>) async throws -> Void
    @ObservationIgnored private var loading: Task<Void, Never>?
    private var pendingSave: Task<Void, Never>?
    /// Whether the initial restrictions are available.
    private(set) var ready = false
    /// Whether a new decision is being saved.
    var saving: Bool { pendingSave != nil }
    /// The site whose last change could not be saved.
    private(set) var failedSite: String?
    /// Sites protected in this session whose restriction still needs to be saved.
    private(set) var unsavedBlocks = Set<String>()
    /// Whether another rule would exceed the stored space's capacity.
    var full: Bool { blocked.count >= 10000 }

    /// Creates site rules with memory-only defaults for private and Debug browsing.
    ///
    /// - Parameters:
    ///   - readSpace: Loads script and autoplay rules in one authenticated read when available.
    ///   - saveAutoplay: Replaces only this space’s playback exceptions.
    ///   - downloads: The sites that may save files without a question, or nil to keep them in memory.
    ///   - read: Loads previously blocked authorities from this space.
    ///   - write: Persists the complete replacement after a user action.
    init(
        readSpace: (() async throws -> (Set<String>, Set<String>))? = nil,
        saveAutoplay: @escaping (Set<String>) async throws -> Void = { _ in },
        downloads: DownloadTrust? = nil,
        read: @escaping () async throws -> Set<String> = { [] },
        write: @escaping (Set<String>) async throws -> Void = { _ in }
    ) {
        self.read = readSpace ?? { (try await read(), []) }
        self.saveAutoplay = saveAutoplay
        self.downloads = downloads ?? DownloadTrust()
        self.write = write
    }

    /// Coalesces the first read across windows and waits for earlier settings changes.
    func prepare() async {
        if !ready && loading == nil {
            loading = Task {
                defer { loading = nil }
                do {
                    let (saved, media) = try await read()
                    autoplay = media
                    blocked = Set(saved.map { $0.hasSuffix(":443") ? String($0.dropLast(4)) : $0 })
                    ready = true
                } catch { ready = false }
            }
        }
        await loading?.value
        await flush()
    }

    /// Waits for the space's pending write before navigating or quitting.
    func flush() async {
        while let pendingSave { await pendingSave.value }
    }

    /// Excludes a suspended document loaded without reliable settings from Instant Back.
    ///
    /// - Parameter site: The committed site's normalized HTTPS authority.
    func recordUnavailable(_ site: String) {
        changed.insert(site)
    }

    /// Checks one exact HTTPS authority against the local autoplay exceptions.
    ///
    /// - Parameter site: The normalized authority.
    /// - Returns: False until rules load and for every site without an exception.
    func allowsAutoplay(_ site: String) -> Bool {
        ready && autoplay.contains(site)
    }

    /// Returns the permitted top site for a secure navigation, or nil to require a gesture.
    ///
    /// - Parameter url: The top-level request or response URL.
    /// - Returns: The normalized authority when the user has allowed it.
    func autoplaySite(_ url: URL?) -> String? {
        guard let url, url.scheme?.lowercased() == "https", let address = WebAddress(url) else { return nil }
        let site = DeviceRequest.authority(address)
        return allowsAutoplay(site) ? site : nil
    }

    /// Applies a grant only after saving and revokes immediately even if the save fails.
    ///
    /// - Parameters:
    ///   - site: The exact site shown in the security panel.
    ///   - allow: Whether future pages may start playback without a gesture.
    func setAutoplay(_ site: String, allow: Bool) {
        guard ready, !saving, allow != allowsAutoplay(site) || playbackFailure == site,
            let url = URL(string: "https://" + site, encodingInvalidCharacters: false),
            let address = WebAddress(url), DeviceRequest.authority(address) == site
        else { return }
        if !allow {
            autoplay.remove(site)
            changed.insert(site)
            for page in webKitPages.allObjects { page.revokeAutoplay(using: self) }
        }
        pendingSave = Task {
            defer { pendingSave = nil }
            var proposed = autoplay
            if allow { proposed.insert(site) }
            do {
                guard proposed.count <= 256 else { throw LocalStorage.Failure.invalid }
                try await saveAutoplay(proposed)
                autoplay = proposed
                changed.insert(site)
                playbackFailure = nil
            } catch {
                playbackFailure = site
            }
        }
    }

    /// Checks whether the main document may execute page scripts.
    ///
    /// - Parameter site: A normalized HTTPS authority.
    /// - Returns: False until rules load and whenever a block applies.
    func allows(_ site: String) -> Bool {
        ready && !blocked.contains(site) && !unsavedBlocks.contains(site)
    }

    /// Rejects suspended pages whose original settings may be stale.
    ///
    /// - Parameter site: The history item's normalized HTTPS authority.
    /// - Returns: Whether the site's rule has remained unchanged in this session.
    func canResume(_ site: String) -> Bool {
        ready && !saving && !changed.contains(site)
    }

    /// Changes a site for future loads or retries a temporary block.
    ///
    /// Failed writes always leave the site blocked until a successful change or quit.
    ///
    /// - Parameters:
    ///   - site: The authority shown in the native site controls.
    ///   - allow: Whether new pages at this site can run JavaScript.
    func set(_ site: String, allow: Bool) {
        guard ready, !saving, allow != allows(site) || unsavedBlocks.contains(site),
            let url = URL(string: "https://" + site, encodingInvalidCharacters: false),
            let address = WebAddress(url), DeviceRequest.authority(address) == site
        else { return }
        if allow, unsavedBlocks.remove(site) != nil {
            updateChromium()
            if failedSite == site { failedSite = nil }
            changed.insert(site)
            return
        }
        pendingSave = Task {
            defer { pendingSave = nil }
            defer { updateChromium() }
            var proposed = blocked
            if allow { proposed.remove(site) } else { proposed.insert(site) }
            // Give the requested change priority. Other temporary blocks stay in force.
            let combined = proposed.union(unsavedBlocks)
            if combined.count <= 10000 { proposed = combined }
            do {
                guard proposed.count <= 10000 else { throw LocalStorage.Failure.invalid }
                try await write(proposed)
                blocked = proposed
                if !allow { frameRevision = UUID() }
                changed.insert(site)
                unsavedBlocks.subtract(proposed)
                failedSite = nil
            } catch {
                if !allow {
                    frameRevision = UUID()
                    changed.insert(site)
                    unsavedBlocks.insert(site)
                }
                failedSite = site
            }
        }
    }

    #if DEBUG
        /// Creates in-memory settings for the site control previews.
        ///
        /// - Parameters:
        ///   - available: Whether the initial settings could be read.
        ///   - failure: The site whose change failed, if any.
        /// - Returns: A policy with no stored restrictions.
        static func preview(available: Bool, failure: String?) -> ScriptPolicy {
            let rules = ScriptPolicy()
            rules.ready = available
            rules.failedSite = failure
            if let failure {
                rules.unsavedBlocks.insert(failure)
            }
            return rules
        }
    #endif

    /// Resolves script permission for an embedded document against both HTTPS sites.
    ///
    /// - Parameters:
    ///   - url: The embedded request or final response.
    ///   - parent: The committed top-level location.
    ///   - running: Whether the current main document actually received script permission.
    ///   - policy: The owning space’s rules, or nil if unavailable.
    /// - Returns: True only when both sites currently permit scripts.
    static func allowsFrame(_ url: URL?, parent: PageLocation, running: Bool, using policy: ScriptPolicy?) -> Bool {
        guard running, case .web(let top, _) = parent, let policy, !policy.saving else { return false }
        return allows(top.url, using: policy) && allows(url, using: policy)
    }

    /// Verifies that a response can use the preferences selected for its request.
    ///
    /// - Parameters:
    ///   - url: The final URL after any redirects.
    ///   - policy: The destination policy, absent when scripts must stay off.
    ///   - enabled: The permission sent to WebKit before loading.
    /// - Returns: Whether the original permission matches the final destination.
    static func accepts(_ url: URL?, using policy: ScriptPolicy?, enabled: Bool) -> Bool {
        allows(url, using: policy) == enabled
    }

    /// Resolves script permission from the destination before the navigation starts.
    ///
    /// - Parameters:
    ///   - url: The requested or final URL.
    ///   - policy: The destination rules, memory-only for a private session.
    /// - Returns: True only for a checked, allowed HTTPS site.
    static func allows(_ url: URL?, using policy: ScriptPolicy?) -> Bool {
        guard let policy, let url, url.scheme?.lowercased() == "https", let address = WebAddress(url) else {
            return false
        }
        return policy.allows(DeviceRequest.authority(address))
    }
}
