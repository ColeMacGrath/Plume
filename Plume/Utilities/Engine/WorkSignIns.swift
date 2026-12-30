import CryptoKit
import Foundation
import Observation
import Security

/// Something this Mac already holds that can sign a person in without typing.
nonisolated enum WorkProof: Codable, Hashable, Sendable {
    /// The Mac's work account, through Kerberos or Windows sign-in.
    case account
    /// One certificate, known by its name and the SHA-256 digest of its bytes.
    case certificate(name: String, digest: Data)

    /// The certificate's name, or nil for the work account.
    var name: String? {
        if case .certificate(let name, _) = self { name } else { nil }
    }

    /// Whether two describe the same account or certificate.
    ///
    /// A name alone proves nothing.
    ///
    /// - Parameter other: Another account or certificate.
    /// - Returns: True for equal digests, or for two work accounts.
    func same(_ other: WorkProof) -> Bool {
        switch (self, other) {
        case (.account, .account): true
        case (.certificate(_, let first), .certificate(_, let second)): first == second
        default: false
        }
    }
}

/// A site that may use the work account or a certificate without asking again.
nonisolated struct WorkChoice: Codable, Equatable, Identifiable, Sendable {
    /// The exact HTTPS authority of the server.
    let site: String
    /// What it may use.
    let proof: WorkProof
    /// The choice's identity in a list.
    ///
    /// A renewed certificate often keeps its name, so the digest decides.
    var id: String { site + "|" + (fingerprint ?? "") }
    /// The certificate's digest as text, or nil for the work account.
    var fingerprint: String? {
        guard case .certificate(_, let digest) = proof else { return nil }
        return digest.map { ($0 < 16 ? "0" : "") + String($0, radix: 16, uppercase: true) }.joined()
    }
}

/// The choices of one ordinary space about work sign-in.
///
/// A website never learns that Plume has a work account or a certificate until the person agrees.
@Observable final class WorkSignIns {
    /// Every site that may sign in without asking, ordered by name.
    private(set) var choices: [WorkChoice] = []
    /// Whether the last change couldn't be saved.
    private(set) var failed = false

    /// The most sites one space remembers.
    static let limit = 256

    private let defaults: UserDefaults?
    private let name: String

    /// Opens the space's choices.
    ///
    /// - Parameters:
    ///   - space: The ordinary space.
    ///   - defaults: Where the sealed list is kept, or nil to keep it in memory.
    init(space: UUID, defaults: UserDefaults?) {
        self.defaults = defaults
        name = "work." + space.uuidString
        // An older list put back in place could restore a choice the person removed.
        guard let bytes = defaults?.data(forKey: "protected." + name),
            (try? DecisionReceipt.matches(bytes, key: name)) == true,
            let saved: [WorkChoice] = ProtectedPreference.read(name, in: defaults), saved.count <= Self.limit
        else { return }
        choices = saved
    }

    /// Whether a site may use something without asking.
    ///
    /// - Parameters:
    ///   - proof: The account or certificate.
    ///   - site: The exact HTTPS authority of the server.
    /// - Returns: True only after the person chose Always for both.
    func trusts(_ proof: WorkProof, on site: String) -> Bool {
        choices.contains { $0.site == site && $0.proof.same(proof) }
    }

    /// Whether a site has any saved choice.
    ///
    /// - Parameter site: The exact HTTPS authority.
    /// - Returns: True for a site the person marked as safe.
    func knows(_ site: String) -> Bool { choices.contains { $0.site == site } }

    /// Remembers one site.
    ///
    /// - Parameters:
    ///   - proof: The account or certificate it may use.
    ///   - site: The exact HTTPS authority of the server.
    func allow(_ proof: WorkProof, on site: String) {
        guard !trusts(proof, on: site) else { return }
        guard choices.count < Self.limit else { return failed = true }
        store(
            (choices + [WorkChoice(site: site, proof: proof)]).sorted {
                ($0.site, $0.proof.name ?? "", $0.id) < ($1.site, $1.proof.name ?? "", $1.id)
            })
    }

    /// Tells apart two certificates with the same name on the same site, such as one and its renewal.
    ///
    /// - Parameter choice: A saved choice.
    /// - Returns: The end of its fingerprint, or nil when the name is enough.
    func mark(of choice: WorkChoice) -> String? {
        guard
            choices.contains(where: {
                $0.site == choice.site && $0.id != choice.id && $0.proof.name == choice.proof.name
            })
        else { return nil }
        return choice.fingerprint.map { String($0.suffix(8)) }
    }

    /// Forgets one site, which has to ask again.
    ///
    /// - Parameter choice: The choice to remove.
    func remove(_ choice: WorkChoice) { store(choices.filter { $0 != choice }) }

    /// Forgets everything one server may use.
    ///
    /// - Parameter site: The exact HTTPS authority.
    /// - Returns: False when the change couldn't be saved.
    func forget(_ site: String) -> Bool {
        guard knows(site) else { return true }
        store(choices.filter { $0.site != site })
        return !failed
    }

    /// Forgets every site with the space.
    func erase() {
        ProtectedPreference.clear(name, in: defaults)
        choices = []
        failed = false
    }

    private func store(_ next: [WorkChoice]) {
        if let defaults {
            ProtectedPreference.write(next, key: name, in: defaults)
            guard let bytes = defaults.data(forKey: "protected." + name),
                ProtectedPreference.read(name, in: defaults) == next
            else { return failed = true }
            do { try DecisionReceipt.record(bytes, key: name) } catch { return failed = true }
        }
        choices = next
        failed = false
    }
}

/// A certificate in the keychain that its owner can sign in with.
nonisolated struct WorkCertificate: Sendable {
    /// Its name and digest.
    let proof: WorkProof
    /// What WebKit needs to use it for one connection.
    let credential: URLCredential

    /// Finds the certificates a server would accept.
    ///
    /// Looking for them never opens a system question. macOS asks by itself before the first use of a private key.
    ///
    /// - Parameter issuers: The names of the authorities the server accepts, or none for any.
    /// - Returns: At most 20 certificates that are valid today.
    @concurrent static func matching(_ issuers: [Data]) async -> [WorkCertificate] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassIdentity, kSecReturnRef as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
        ]
        if !issuers.isEmpty { query[kSecMatchIssuers as String] = issuers }
        var result: CFTypeRef?
        // Security writes a retained result only into this local variable during the synchronous call.
        guard unsafe SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
            let identities = result as? [SecIdentity]
        else { return [] }
        return Array(identities.lazy.compactMap { WorkCertificate($0) }.prefix(20))
    }

    /// Describes one keychain identity.
    ///
    /// The result is nil for a certificate that isn't valid today.
    ///
    /// - Parameter identity: A certificate with its private key.
    init?(_ identity: SecIdentity) {
        var found: SecCertificate?
        guard unsafe SecIdentityCopyCertificate(identity, &found) == errSecSuccess, let certificate = found,
            let start = SecCertificateCopyNotValidBeforeDate(certificate) as Date?,
            let end = SecCertificateCopyNotValidAfterDate(certificate) as Date?, start <= .now, end > .now
        else { return nil }
        proof = .certificate(
            name: PageQuestion.clean(SecCertificateCopySubjectSummary(certificate) as String? ?? ""),
            digest: Data(SHA256.hash(data: SecCertificateCopyData(certificate) as Data)))
        // WebKit must ask again for the next connection, so a choice ends when Plume says so.
        credential = URLCredential(identity: identity, certificates: nil, persistence: .none)
    }
}
