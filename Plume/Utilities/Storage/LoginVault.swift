import Foundation
import Observation

/// The logins a person saved in one space, and their choice about saving more.
///
/// Names stay in memory after the first use. Passwords are opened one at a time and never kept.
@Observable final class LoginVault {
    /// Every saved login, ordered by site and name.
    private(set) var logins: [SavedLogin] = []
    /// Every passkey, ordered by site and name.
    private(set) var passkeys: [SavedPasskey] = []
    /// Sites where Plume must not offer to save.
    private(set) var never: Set<String> = []
    /// Whether Plume offers to save new logins in this space.
    private(set) var offers = true
    /// Whether the file was opened.
    private(set) var ready = false
    /// Whether the last read or write failed.
    private(set) var failed = false
    private let file: LoginFile

    /// Creates an unopened vault, which reads nothing until a login field or Settings needs it.
    ///
    /// - Parameter file: The space's sealed file.
    init(file: LoginFile) {
        self.file = file
    }

    private static var open: [UUID: LoginVault] = [:]

    /// The single vault of an ordinary space.
    ///
    /// Windows share it, so one can't overwrite what another saved.
    ///
    /// - Parameters:
    ///   - space: The ordinary space.
    ///   - file: Describes the space's file on first use.
    /// - Returns: The same vault for every window.
    static func shared(_ space: UUID, file: () -> LoginFile) -> LoginVault {
        if let vault = open[space] { return vault }
        let vault = LoginVault(file: file())
        open[space] = vault
        return vault
    }

    /// Lets go of a deleted space’s vault, so nothing can write its file again.
    ///
    /// - Parameter space: The space that is gone.
    static func forget(_ space: UUID) { open[space] = nil }

    /// The folder for sealed logins inside the app's container.
    static var directory: URL { URL.applicationSupportDirectory.appending(path: "Logins", directoryHint: .isDirectory) }

    private func show(_ contents: LoginFile.Contents) {
        logins = contents.logins.sorted {
            $0.site == $1.site
                ? $0.name.localizedStandardCompare($1.name) == .orderedAscending
                : $0.site.localizedStandardCompare($1.site) == .orderedAscending
        }
        passkeys = contents.passkeys.sorted { ($0.site, $0.name) < ($1.site, $1.name) }
        never = contents.never
        offers = contents.offers
        ready = true
        failed = false
    }

    private func change(_ work: (LoginFile) async throws -> LoginFile.Contents) async -> Bool {
        do {
            show(try await work(file))
            return true
        } catch {
            failed = true
            return false
        }
    }

    /// Opens the file once.
    func prepare() async {
        guard !ready else { return }
        _ = await change { try await $0.contents() }
    }

    /// Names the same site with or without `www.`, when both surely belong to one owner.
    ///
    /// Every other host stays separate. Under a shared suffix such as `github.io`, `www` can be another person.
    private static func counterpart(_ site: String) -> String? {
        let bare = site.hasPrefix("www.") ? String(site.dropFirst(4)) : site
        guard let host = URL(string: "https://" + bare)?.host()?.lowercased(), host.contains("."),
            !host.hasPrefix("www."), !host.contains(":"), !host.allSatisfy({ $0.isNumber || $0 == "." }),
            PasskeyRequest.registrable(host, "www." + host)
        else { return nil }
        return site == bare ? "www." + bare : bare
    }

    private static func names(_ site: String) -> Set<String> { Set([site, counterpart(site)].compactMap { $0 }) }

    /// The logins saved on a site.
    ///
    /// - Parameter site: The verified HTTPS authority of the visible page.
    /// - Returns: The matches. Subdomains and other ports never match.
    func matches(_ site: String) -> [SavedLogin] {
        guard !logins.isEmpty else { return [] }
        let names = Self.names(site)
        return logins.filter { names.contains($0.site) }
    }

    /// Whether Plume may offer to save a login on a site.
    ///
    /// - Parameter site: The verified HTTPS authority.
    /// - Returns: False when the person turned offers off, or when the file can't be read.
    func mayOffer(_ site: String) -> Bool { ready && offers && never.isDisjoint(with: Self.names(site)) }

    /// Seals a login.
    ///
    /// - Parameters:
    ///   - password: The password to seal.
    ///   - name: The name on the site.
    ///   - site: The exact HTTPS authority.
    /// - Returns: False when nothing was saved.
    func save(_ password: String, name: String, site: String) async -> Bool {
        // Keep the address the login already has, so www and the bare name don't become two logins.
        let known = matches(site).first { $0.name == name }?.site ?? site
        return await change { try await $0.save(password, name: name, site: known) }
    }

    /// Opens one password after Touch ID or the Mac's password.
    ///
    /// - Parameter login: The login the person picked.
    /// - Returns: The password, or nil after a refusal or a failure.
    func password(for login: SavedLogin) async -> String? {
        let reason = String(localized: "use your saved login for \(login.site)")
        return try? await file.password(for: login.id, reason: reason)
    }

    /// Deletes a login.
    ///
    /// - Parameter login: The login to delete.
    func remove(_ login: SavedLogin) async { _ = await change { try await $0.remove(login.id) } }

    // MARK: Passkeys

    /// The passkeys of a site.
    ///
    /// - Parameter site: The exact domain that owns them.
    /// - Returns: The matches.
    func passkeys(_ site: String) -> [SavedPasskey] { passkeys.filter { $0.site == site } }

    /// Checks that the Mac's owner is there before creating a passkey.
    ///
    /// - Parameter site: The domain that will own it.
    /// - Returns: False after a refusal.
    func verify(creating site: String) async -> Bool {
        await file.verify(String(localized: "create a passkey for \(site)"))
    }

    /// Seals a new passkey.
    ///
    /// - Parameters:
    ///   - passkey: What the site knows about it.
    ///   - key: The private key.
    /// - Returns: False when nothing was saved.
    func save(_ passkey: SavedPasskey, key: PasskeyKey) async -> Bool {
        await change { try await $0.save(passkey, key: key) }
    }

    /// Opens a passkey's private key after Touch ID or the Mac's password.
    ///
    /// - Parameter passkey: The passkey the person picked.
    /// - Returns: The key, or nil after a refusal or a failure.
    func key(for passkey: SavedPasskey) async -> PasskeyKey? {
        let reason = String(localized: "sign in to \(passkey.site) with a passkey")
        return try? await file.key(for: passkey, reason: reason)
    }

    /// Deletes a passkey.
    ///
    /// - Parameter passkey: The passkey to delete.
    func remove(_ passkey: SavedPasskey) async { _ = await change { try await $0.remove(passkey) } }

    /// Changes whether Plume offers to save.
    ///
    /// - Parameters:
    ///   - offers: The choice.
    ///   - site: One site, or nil for the whole space.
    /// - Returns: False when the choice couldn't be saved.
    @discardableResult func offer(_ offers: Bool, on site: String? = nil) async -> Bool {
        await change { try await $0.offer(offers, on: site) }
    }

    /// Deletes every login with its space, or an unreadable file at the person's request.
    ///
    /// - Returns: False when the file is still there.
    @discardableResult func erase() async -> Bool {
        do {
            try await file.erase()
            show(LoginFile.Contents())
            return true
        } catch {
            failed = true
            return false
        }
    }
}
