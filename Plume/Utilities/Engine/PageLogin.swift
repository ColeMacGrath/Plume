import Foundation
import Observation

/// A login the person just used, kept in memory until they decide whether to save it.
struct LoginDraft: Equatable, Identifiable {
    /// The offer's identity, which protects against stale clicks.
    let id = UUID()
    /// The verified site where it was typed.
    let site: String
    /// The name, which can be empty.
    let name: String
    /// The password, which only ``LoginVault`` may store.
    let password: String
    /// Whether the site already has a saved login with this name.
    let known: Bool
}

/// The login suggestions and the offer to save for one page.
///
/// Suggestions appear only on a field of an existing login that the person focused, on a verified HTTPS page.
@Observable final class PageLogin {
    /// The field that shows suggestions now.
    private(set) var field: LoginField?
    /// The saved logins for the field's site.
    private(set) var matches: [SavedLogin] = []
    /// The passkeys the page accepts for this field.
    private(set) var passkeys: [SavedPasskey] = []
    /// The row chosen with the arrow keys, counting the last row for other passwords.
    private(set) var row: Int?
    /// The login waiting for a decision about saving.
    private(set) var draft: LoginDraft?
    /// Whether the last attempt to save failed.
    private(set) var failed = false
    /// Whether Plume couldn't remember to stop offering on this site.
    private(set) var unsaved = false

    /// The most saved logins one field lists.
    static let rows = 5

    @ObservationIgnored private weak var page: PageNavigation?
    @ObservationIgnored private var waiting: LoginDraft?
    /// A login just typed, until the saved ones are open and say whether to offer it.
    @ObservationIgnored private var submission: (id: UUID, site: String, name: String, password: String)?
    @ObservationIgnored private var lastName: (site: String, name: String, typed: ContinuousClock.Instant)?
    @ObservationIgnored private var checking: Task<Void, Never>?
    @ObservationIgnored private var expiry: Task<Void, Never>?
    @ObservationIgnored private var opening = false
    @ObservationIgnored private var shown = ContinuousClock.now
    /// Writes a name and a password into the focused login, only while the document has the given origin.
    @ObservationIgnored var fill: ((_ name: String, _ password: String, _ origin: String) async -> Bool)?
    /// Reports whether the page still shows a password field, or nil when it can't tell.
    @ObservationIgnored var showsPassword: (() async -> Bool?)?

    /// Connects the page once, when it is created.
    ///
    /// - Parameter page: The owner.
    func attach(_ page: PageNavigation) { self.page = page }

    private var vault: LoginVault? { page?.privacyStore?.logins }

    // MARK: Suggestions

    /// Shows or hides suggestions for the field the engine found.
    ///
    /// - Parameter found: The focused field, or nil after typing, scrolling or leaving it.
    func offer(_ found: LoginField?) {
        guard let found, let page, let site = page.secureSite, page.canAnswerDevice, !page.awaitingSiteCommit,
            !page.showingScripts, !opening
        else { return hide() }
        guard field != found else { return }
        row = nil
        matches = Array((vault?.matches(site) ?? []).prefix(Self.rows))
        passkeys = found.named ? Array(page.passkeys.suggestions.prefix(Self.rows)) : []
        field = found
        shown = .now
        guard let vault, !vault.ready else { return }
        Task { [weak self, weak vault] in
            await vault?.prepare()
            guard let self, let vault, field == found, self.page?.secureSite == site else { return }
            matches = Array(vault.matches(site).prefix(Self.rows))
        }
    }

    /// Hides the suggestions until the person returns to a login field.
    func hide() {
        guard field != nil else { return }
        field = nil
        matches = []
        passkeys = []
        row = nil
    }

    /// Whether the list has been there long enough to be read.
    ///
    /// A website could focus the field just as the person clicks or types.
    var answerable: Bool { field != nil && shown.duration(to: .now) >= QuestionTiming.readable }

    /// Moves between suggestions with the arrow keys.
    ///
    /// - Parameter step: One for Down Arrow, minus one for Up Arrow.
    func move(_ step: Int) {
        guard field != nil else { return }
        let next = (row ?? -1) + step
        row = next < 0 ? nil : min(next, passkeys.count + matches.count)
    }

    /// Uses the row chosen with the arrow keys, except a passkey, which needs a click.
    ///
    /// - Returns: False when no row is chosen, so Return still belongs to the page.
    func confirm() -> Bool {
        guard field != nil, let row else { return false }
        guard answerable, !passkeys.indices.contains(row) else { return true }
        let index = row - passkeys.count
        if matches.indices.contains(index) {
            use(matches[index])
        } else {
            choose()
        }
        return true
    }

    /// Fills a saved login after Touch ID or the Mac's password.
    ///
    /// - Parameter login: The login the person picked.
    func use(_ login: SavedLogin) {
        guard let page, let vault, let field, matches.contains(login), let site = page.secureSite,
            vault.matches(site).contains(login), !opening
        else { return }
        let document = page.searchIdentity
        opening = true
        hide()
        Task { [weak self] in
            // A name-only step needs no password, so it doesn't ask for Touch ID.
            let password = field.secret ? await vault.password(for: login) : ""
            guard let self else { return }
            opening = false
            // The page may have gone elsewhere while the system panel was open.
            guard let password, let page = self.page, page.searchIdentity == document, page.secureSite == site,
                vault.matches(site).contains(login)
            else { return }
            lastName = (site, login.name, .now)
            _ = await fill?(login.name, password, "https://" + site)
        }
    }

    /// Signs in with a passkey after Touch ID or the Mac's password.
    ///
    /// - Parameter passkey: The passkey the person picked.
    func use(_ passkey: SavedPasskey) {
        guard let page, passkeys.contains(passkey) else { return }
        hide()
        Task { await page.passkeys.use(passkey) }
    }

    /// Opens a native card where macOS can insert a login from Passwords.
    func choose() {
        guard let page, let field, let site = page.secureSite, page.canAnswerDevice else { return }
        let document = page.searchIdentity
        hide()
        page.panels.ask(
            site: site, kind: .fill(name: field.named, password: field.secret), message: "", clicked: true
        ) { [weak self] answer in
            guard let self, let login = PageQuestion.filled(answer), let page = self.page,
                page.searchIdentity == document, page.secureSite == site
            else { return }
            Task { [weak self] in
                let origin = "https://" + site
                guard let self, await fill?(login.name, login.password, origin) == true else { return }
                submitted(name: login.name, password: login.password, origin: origin)
            }
        }
    }

    // MARK: Saving

    /// Remembers a typed login until the page accepts it.
    ///
    /// - Parameters:
    ///   - name: The typed name, or an empty text when this step had none.
    ///   - password: The typed password, or an empty text for a step that only asks for a name.
    ///   - origin: The origin of the document that was read, which must be the verified page.
    func submitted(name: String, password: String, origin: String) {
        guard let page, let site = page.secureSite, origin == "https://" + site, let vault,
            name.utf8.count <= LoginFile.longest,
            password.utf8.count <= LoginFile.longest
        else { return }
        var name = name
        if password.isEmpty {
            if !name.isEmpty { lastName = (site, name, .now) }
            return
        }
        // Many sites ask for the name first and the password on the next page.
        if name.isEmpty, let lastName, lastName.site == site, lastName.typed.duration(to: .now) < .seconds(300) {
            name = lastName.name
        }
        expire()
        let id = UUID()
        submission = (id, site, name, password)
        // The task knows only which login it is for. It finds nothing once that login was dropped or replaced.
        Task { [weak self] in
            await vault.prepare()
            guard let self, let typed = submission, typed.id == id else { return }
            submission = nil
            guard vault.mayOffer(typed.site) else { return }
            draft = nil
            waiting = LoginDraft(
                site: typed.site, name: typed.name, password: typed.password,
                known: vault.matches(typed.site).contains { $0.name == typed.name })
            // Sign-ins without a new page: look a few times, then leave it to the next page.
            check(after: [2, 3, 6])
        }
    }

    /// Limits how long a typed password stays in memory.
    private func expire() {
        expiry?.cancel()
        expiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(120)) } catch { return }
            self?.forget()
        }
    }

    private func check(after delays: [Double]) {
        checking?.cancel()
        checking = Task { [weak self] in
            for delay in delays {
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                guard let self, let waiting else { return }
                // A password field that is still there usually means the site refused the login.
                guard let page, !page.isLoading, await showsPassword?() == false, !Task.isCancelled,
                    self.waiting == waiting
                else { continue }
                self.waiting = nil
                failed = false
                unsaved = false
                draft = waiting
                return
            }
        }
    }

    /// Hides suggestions when a new document replaces the old one.
    func committed() { hide() }

    /// Looks again once a page has loaded.
    func finished() {
        if waiting != nil { check(after: [0.5, 2]) }
    }

    /// Saves the login on offer.
    ///
    /// - Parameter item: The offer the person saw.
    func save(_ item: LoginDraft) {
        guard draft == item, let vault else { return }
        Task { [weak self] in
            let saved = await vault.save(item.password, name: item.name, site: item.site)
            guard let self, draft == item else { return }
            if saved { forget() } else { failed = true }
        }
    }

    /// Stops offering to save on this site and drops the login.
    ///
    /// - Parameter item: The offer the person saw, which comes back if the choice couldn't be saved.
    func never(_ item: LoginDraft) {
        guard draft == item, let vault else { return }
        forget()
        Task { [weak self] in
            guard await !vault.offer(false, on: item.site), let self, draft == nil, waiting == nil,
                page?.secureSite == item.site
            else { return }
            unsaved = true
            draft = item
            expire()
        }
    }

    /// Drops the typed login without saving it.
    func forget() {
        expiry?.cancel()
        checking?.cancel()
        expiry = nil
        checking = nil
        submission = nil
        waiting = nil
        draft = nil
        failed = false
        unsaved = false
    }

    /// Drops everything when the page closes.
    func close() {
        hide()
        forget()
        lastName = nil
        fill = nil
        showsPassword = nil
    }

    #if DEBUG
        /// Shows suggestions under a fixed field, for previews.
        ///
        /// - Returns: A state without a page, so its rows do nothing.
        static func preview() -> PageLogin {
            let login = PageLogin()
            login.field = LoginField(x: 40, y: 40, width: 260, height: 28, named: true, secret: true)
            return login
        }
    #endif
}
