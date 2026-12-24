import Foundation
import Observation

/// What a passkey card asks.
enum PasskeyPrompt: Equatable {
    /// Create one for this account name, which can be empty.
    case create(name: String)
    /// Pick one of these.
    case choose([SavedPasskey])
    /// The account already has one.
    case exists
    /// This space has none the site accepts.
    case missing
}

/// Creates and uses passkeys for one page after a native decision and Touch ID.
@Observable final class PagePasskeys {
    private struct Waiting {
        /// Plume's own number, because the page chooses the one in the request and can repeat it.
        let token = UUID()
        let request: PasskeyRequest
        let owner: String
        let origin: String
        let document: UUID
        let reply: CheckedContinuation<String, Never>
    }

    /// A page's silent request, answered when the person picks a passkey under a login field.
    private var waiting: Waiting?
    @ObservationIgnored private weak var page: PageNavigation?
    /// The call whose card or Touch ID panel is open.
    @ObservationIgnored private var active: (id: Int, token: UUID)?

    /// Connects the page once, when it is created.
    ///
    /// - Parameter page: The owner.
    func attach(_ page: PageNavigation) { self.page = page }

    private var vault: LoginVault? { page?.privacyStore?.logins }

    /// Whether the document that asked is still the verified page.
    private func holds(_ document: UUID, _ origin: String) -> Bool {
        guard let page, let site = page.secureSite else { return false }
        return page.searchIdentity == document && origin == "https://" + site && !page.awaitingSiteCommit
    }

    /// Answers one call from the page.
    ///
    /// - Parameters:
    ///   - text: The page's request.
    ///   - origin: The document's origin, supplied by the engine.
    ///   - clicked: Whether the person just used the page.
    /// - Returns: JSON for the page. Every refusal by the person looks the same.
    func answer(_ text: String, origin: String, clicked: Bool) async -> String {
        guard let request = PasskeyRequest.read(text) else { return PasskeyAnswer.refused(.notAllowed) }
        if request.kind == .cancel {
            cancel(request.id)
            return "{}"
        }
        guard let page, let vault, holds(page.searchIdentity, origin), let site = page.secureSite else {
            return PasskeyAnswer.refused(.notAllowed)
        }
        guard let owner = request.owner(on: site) else { return PasskeyAnswer.refused(.security) }
        let document = page.searchIdentity
        await vault.prepare()
        guard vault.ready, holds(document, origin) else { return PasskeyAnswer.refused(.notAllowed) }
        if request.conditional {
            forget()
            return await withCheckedContinuation { reply in
                waiting = Waiting(request: request, owner: owner, origin: origin, document: document, reply: reply)
            }
        }
        guard page.canAnswerDevice, active == nil else { return PasskeyAnswer.refused(.notAllowed) }
        let token = UUID()
        active = (request.id, token)
        defer { if active?.token == token { active = nil } }
        do {
            return try await request.kind == .create
                ? create(request, owner: owner, origin: origin, document: document, clicked: clicked, token)
                : choose(request, owner: owner, origin: origin, document: document, clicked: clicked, token)
        } catch {
            return PasskeyAnswer.refused(error as? PasskeyRequest.Refusal ?? .notAllowed)
        }
    }

    private func ask(_ prompt: PasskeyPrompt, clicked: Bool) async -> String? {
        guard let page, let site = page.secureSite else { return nil }
        return await withCheckedContinuation { reply in
            page.panels.ask(site: site, kind: .passkey(prompt), message: "", clicked: clicked) {
                reply.resume(returning: $0)
            }
        }
    }

    private func create(
        _ request: PasskeyRequest, owner: String, origin: String, document: UUID, clicked: Bool, _ token: UUID
    ) async throws -> String {
        guard let vault, let user = request.user else { throw PasskeyRequest.Refusal.notAllowed }
        guard let algorithm = request.algorithm else { throw PasskeyRequest.Refusal.notSupported }
        let known = Set(request.credentials ?? [])
        if vault.passkeys(owner).contains(where: { known.contains($0.id) }) {
            // The page learns this only after the person has seen it.
            let seen = await ask(.exists, clicked: clicked) != nil
            throw seen ? PasskeyRequest.Refusal.invalidState : .notAllowed
        }
        guard await ask(.create(name: request.name ?? ""), clicked: clicked) != nil, holds(document, origin),
            await vault.verify(creating: owner), active?.token == token, holds(document, origin)
        else { throw PasskeyRequest.Refusal.notAllowed }
        let key = try PasskeyKey(algorithm)
        let passkey = SavedPasskey(
            id: Data((0..<32).map { _ in UInt8.random(in: 0...255) }), site: owner, user: user,
            name: request.name ?? "", algorithm: algorithm)
        guard await vault.save(passkey, key: key) else { throw PasskeyRequest.Refusal.notAllowed }
        return PasskeyAnswer.created(passkey, key: key, client: request.clientData(origin: origin))
    }

    private func candidates(_ request: PasskeyRequest, _ owner: String) -> [SavedPasskey] {
        let accepted = Set(request.credentials ?? [])
        return (vault?.passkeys(owner) ?? []).filter { accepted.isEmpty || accepted.contains($0.id) }
    }

    private func choose(
        _ request: PasskeyRequest, owner: String, origin: String, document: UUID, clicked: Bool, _ token: UUID
    ) async throws -> String {
        let found = candidates(request, owner)
        let choice = await ask(found.isEmpty ? .missing : .choose(found), clicked: clicked)
        guard let choice, let passkey = found.first(where: { $0.id.base64URL == choice }) else {
            throw PasskeyRequest.Refusal.notAllowed
        }
        return try await sign(passkey, request, origin: origin, document: document, token)
    }

    private func sign(
        _ passkey: SavedPasskey, _ request: PasskeyRequest, origin: String, document: UUID, _ token: UUID
    ) async throws -> String {
        guard holds(document, origin), let key = await vault?.key(for: passkey), active?.token == token,
            holds(document, origin)
        else {
            throw PasskeyRequest.Refusal.notAllowed
        }
        return try PasskeyAnswer.signed(passkey, key: key, client: request.clientData(origin: origin))
    }

    // MARK: Under a login field

    /// The passkeys to list under a login field, when the page asked for them.
    var suggestions: [SavedPasskey] {
        guard let waiting, holds(waiting.document, waiting.origin) else { return [] }
        return candidates(waiting.request, waiting.owner)
    }

    /// Signs in with a passkey picked under a field.
    ///
    /// A refusal keeps the page waiting, so the person can pick again.
    ///
    /// - Parameter passkey: One of ``suggestions``.
    func use(_ passkey: SavedPasskey) async {
        guard let waiting, suggestions.contains(passkey), active == nil else { return }
        let token = UUID()
        active = (waiting.request.id, token)
        defer { if active?.token == token { active = nil } }
        let answer = try? await sign(
            passkey, waiting.request, origin: waiting.origin, document: waiting.document, token)
        guard let answer, self.waiting?.token == waiting.token else { return }
        self.waiting = nil
        waiting.reply.resume(returning: answer)
    }

    // MARK: Ending

    private func cancel(_ id: Int) {
        if waiting?.request.id == id { forget() }
        guard active?.id == id, let page else { return }
        // An answer that arrives later fails the check on `active`.
        active = nil
        if case .passkey = page.panels.question?.kind { page.panels.cancel() }
    }

    /// Ends the silent request when its document is replaced or closed.
    func forget() {
        guard let waiting else { return }
        self.waiting = nil
        waiting.reply.resume(returning: PasskeyAnswer.refused(.notAllowed))
    }
}
