import Foundation
import Observation

/// The websites in one space that may save files without asking each time.
///
/// Only the person adds a site, in the download question or in the site’s own controls. A trusted site still can’t save
/// an app, an installer or a script by itself. Private windows keep their choices in memory.
@Observable final class DownloadTrust {
    /// The largest number of sites a space remembers.
    nonisolated static let limit = 256

    /// The trusted sites, as exact HTTPS authorities.
    private(set) var sites = Set<String>()
    /// Whether the saved choices are available.
    private(set) var ready = false
    /// The site whose last change couldn’t be saved.
    private(set) var failedSite: String?
    /// Whether a change is being saved.
    var saving: Bool { pendingSave != nil }
    /// Whether a list of these sites would have nothing to show.
    var isEmpty: Bool { sites.isEmpty && failedSite == nil }
    /// Whether another site would exceed the stored limit.
    var full: Bool { sites.count >= Self.limit }

    private let read: () async throws -> Set<String>
    private let write: (Set<String>) async throws -> Void
    @ObservationIgnored private var loading: Task<Void, Never>?
    private var pendingSave: Task<Void, Never>?

    /// Creates the choices of a space, in memory unless both operations store them.
    ///
    /// - Parameters:
    ///   - read: Loads the sites saved in this space.
    ///   - write: Replaces the saved sites after a person changes one.
    init(
        read: @escaping () async throws -> Set<String> = { [] },
        write: @escaping (Set<String>) async throws -> Void = { _ in }
    ) {
        self.read = read
        self.write = write
    }

    /// Loads the choices once, when a question or a settings page needs them.
    ///
    /// After a failed read no site is trusted, and the next call tries again.
    func prepare() async {
        if !ready, loading == nil {
            loading = Task {
                defer { loading = nil }
                do {
                    sites = try await read()
                    ready = true
                } catch { ready = false }
            }
        }
        await loading?.value
        await flush()
    }

    /// Waits until the last change is saved.
    func flush() async {
        while let pendingSave { await pendingSave.value }
    }

    /// Checks one exact site.
    ///
    /// - Parameter site: The verified page’s normalized HTTPS authority.
    /// - Returns: False until the choices load.
    func allows(_ site: String) -> Bool { ready && sites.contains(site) }

    /// Trusts a site or takes the trust back.
    ///
    /// Trust begins only once it is saved. It ends at once, even if that can’t be saved.
    ///
    /// - Parameters:
    ///   - site: The exact site on screen when the person decided.
    ///   - allow: Whether its files save without a question from now on.
    func set(_ site: String, allow: Bool) {
        guard ready, !saving, allow != sites.contains(site) || failedSite == site, Self.valid(site) else { return }
        if !allow { sites.remove(site) }
        pendingSave = Task {
            defer { pendingSave = nil }
            let proposed = allow ? sites.union([site]) : sites
            do {
                guard proposed.count <= Self.limit else { throw LocalStorage.Failure.invalid }
                try await write(proposed)
                sites = proposed
                failedSite = nil
            } catch { failedSite = site }
        }
    }

    /// Accepts only a normalized HTTPS authority without a path, a name or the standard port.
    ///
    /// - Parameter site: A stored or proposed site.
    /// - Returns: Whether it names exactly one website.
    nonisolated static func valid(_ site: String) -> Bool {
        guard let url = URL(string: "https://" + site, encodingInvalidCharacters: false),
            let address = WebAddress(url)
        else { return false }
        return address.authority == site && !site.hasSuffix(":443")
    }
}
