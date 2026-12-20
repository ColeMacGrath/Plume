import Foundation

/// A one-use proposal for an ordinary Plume window without browser results or credentials.
nonisolated struct AssistantProposal: Codable, Identifiable, Sendable {
    /// A distinct cryptographic purpose and preference for the bounded, encrypted request.
    static let key = "assistantProposal"
    /// Acknowledgements contain only the random proposal identifier and outcome.
    static let receipt = "assistantReceipt"
    /// The nonce identifying the native decision.
    var id = UUID()
    /// The opt-in at launch.
    let generation: UUID
    /// The live assistant process.
    var pid = ProcessInfo.processInfo.processIdentifier
    /// The deadline also bounds the usefulness of abandoned preferences after a crash.
    var deadline = Date.now.addingTimeInterval(60)
    /// A tool name, rechecked by the receiving process.
    let name: String
    /// Only the values proposed by the client.
    let fields: [String: String]

    /// Revalidates the complete proposal without consulting any ordinary website data.
    var action: BrowserAction? {
        guard let tool = BrowserTool(rawValue: name), tool.ordinary else { return nil }
        return tool.action(fields)
    }

    /// Protects the proposal using the existing authenticated local storage format.
    /// - Parameter cipher: The owning build’s storage key.
    /// - Returns: A sealed preference.
    /// - Throws: An encoding or authentication failure.
    func seal(_ cipher: StorageCipher) throws -> Data {
        try cipher.seal(JSONEncoder().encode(self), for: Self.key)
    }

    /// Opens a bounded proposal for the current launch only.
    /// - Parameters:
    ///   - bytes: The untrusted shared preference.
    ///   - cipher: This build's local key.
    ///   - generation: The current opt-in.
    /// - Returns: A fresh, validated proposal.
    /// - Throws: On corruption, replay after expiry or invalid arguments.
    static func open(_ bytes: Data, cipher: StorageCipher, generation: UUID) throws -> Self {
        let plain = try cipher.open(bytes, for: key, limit: 8192)
        let value = try JSONDecoder().decode(Self.self, from: plain)
        guard value.generation == generation, (0...60).contains(value.deadline.timeIntervalSinceNow),
            value.action != nil
        else { throw LocalStorage.Failure.invalid }
        return value
    }

    /// Obtains the app’s verified key away from the UI, isolating disposable Debug windows.
    /// - Returns: The existing local cipher.
    /// - Throws: When the local store cannot be authenticated.
    @concurrent static func cipher() async throws -> StorageCipher {
        #if DEBUG
            try WindowTestKeys().create()
        #else
            try await LocalStorage().cipher()
        #endif
    }

    /// Requires the original server, pending ciphertext and opt-in to still match.
    @MainActor func current(_ bytes: Data) -> Bool {
        deadline > .now && AssistantAccess.grant() == generation
            && UserDefaults.standard.data(forKey: Self.key) == bytes
            && AssistantAccess.connections().contains { $0.id == pid }
    }
}

/// Holds one pending request for the ordinary process to apply.
final class AssistantHandoff {
    private var pending: (id: UUID, data: Data, reply: CheckedContinuation<Bool, Never>)?
    private var expiry: Task<Void, Never>?

    /// Waits for one native decision, with no polling or access to the ordinary space registry.
    /// - Parameters:
    ///   - action: Checked proposal for a saved change.
    ///   - generation: The opt-in at launch.
    /// - Returns: True only for a matching success receipt.
    func request(_ action: BrowserAction, generation: UUID) async -> Bool {
        let item = AssistantProposal(generation: generation, name: action.tool.rawValue, fields: action.fields)
        guard action.tool.ordinary, let cipher = try? await AssistantProposal.cipher(),
            let bytes = try? item.seal(cipher), !Task.isCancelled, AssistantAccess.grant() == generation,
            pending == nil
        else { return false }
        let defaults = UserDefaults.standard
        if let other = defaults.data(forKey: AssistantProposal.key),
            let existing = try? AssistantProposal.open(other, cipher: cipher, generation: generation),
            existing.current(other)
        {
            return false
        }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { reply in
                pending = (item.id, bytes, reply)
                defaults.set(bytes, forKey: AssistantProposal.key)
                expiry = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(60)) } catch { return }
                    self?.cancel(item.id)
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.cancel(item.id) }
        }
    }

    private func cancel(_ id: UUID) {
        if pending?.id == id { finish(nil) }
    }

    /// Resolves only a matching receipt or an explicit disconnect.
    /// - Parameter receipt: The single-use result or nil to abort.
    func finish(_ receipt: String?) {
        guard let pending else { return }
        let success = receipt == pending.id.uuidString
        guard receipt == nil || success || receipt == "-" + pending.id.uuidString else { return }
        self.pending = nil
        expiry?.cancel()
        expiry = nil
        let defaults = UserDefaults.standard
        if defaults.data(forKey: AssistantProposal.key) == pending.data {
            defaults.removeObject(forKey: AssistantProposal.key)
        }
        pending.reply.resume(returning: success)
    }
}
