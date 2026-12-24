import CryptoKit
import Foundation
import Testing
@testable import Plume

/// Checks the sealed logins of a space with made-up names and passwords in a disposable folder.
@MainActor struct LoginVaultTests {
    private let folder = URL.temporaryDirectory.appending(path: "Plume logins " + UUID().uuidString)
    private let space = UUID()
    private let cipher: StorageCipher
    private var path: URL { folder.appending(path: space.uuidString + ".logins") }

    init() throws {
        cipher = try StorageCipher(account: UUID(), key: SymmetricKey(size: .bits256))
    }

    private func file(_ space: UUID? = nil, refuses: Bool = false) -> LoginFile {
        LoginFile(
            space: space ?? self.space, directory: folder, cipher: cipher, keys: FakeLoginKeys(refuses: refuses))
    }

    @Test func survivesReopening() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let vault = LoginVault(file: file())
        await vault.prepare()
        #expect(await vault.save("marsh wren", name: "robin", site: "birds.example"))
        let first = try #require(vault.logins.first)
        #expect(await vault.save("night heron", name: "robin", site: "birds.example"))
        #expect(vault.logins == [first])

        let bytes = try Data(contentsOf: path)
        for text in ["robin", "birds.example", "night heron"] { #expect(bytes.range(of: Data(text.utf8)) == nil) }
        let rights = try FileManager.default.attributesOfItem(atPath: path.path)[.posixPermissions] as? Int
        #expect(rights == 0o600)

        let again = LoginVault(file: file())
        await again.prepare()
        #expect(again.logins == [first])
        #expect(await again.password(for: first) == "night heron")
        let refused = LoginVault(file: file(refuses: true))
        await refused.prepare()
        #expect(await refused.password(for: first) == nil)
    }

    /// A subdomain, another port or a similar name can belong to someone else.
    @Test func matchesOnlyTheSavedSite() async {
        defer { try? FileManager.default.removeItem(at: folder) }
        let vault = LoginVault(file: file())
        await vault.prepare()
        #expect(await vault.save("marsh wren", name: "robin", site: "www.birds.example"))
        #expect(vault.matches("birds.example").count == 1)
        for site in [
            "mail.birds.example", "birds.example:8443", "notbirds.example", "example", "www.www.birds.example",
        ] {
            #expect(vault.matches(site).isEmpty)
        }
        #expect(await vault.save("night heron", name: "robin", site: "birds.example"))
        #expect(vault.logins.map(\.site) == ["www.birds.example"])
    }

    /// Under a shared suffix, `www` and the bare name can belong to two people.
    @Test(
        arguments: [
            ("www.birds.example", "birds.example", true), ("birds.co.uk", "www.birds.co.uk", true),
            ("www.birds.example:8443", "birds.example:8443", true), ("www.github.io", "github.io", false),
            ("www.co.uk", "co.uk", false), ("www.example", "example", false), ("www.192.0.2.1", "192.0.2.1", false),
        ])
    func joinsOnlyRealDomains(saved: String, opened: String, same: Bool) async {
        let vault = LoginVault(file: LoginFile(space: space, directory: nil, cipher: nil, keys: FakeLoginKeys()))
        #expect(await vault.save("marsh wren", name: "robin", site: saved))
        #expect(vault.matches(opened).isEmpty == !same)
        #expect(vault.matches(saved).count == 1)
        await vault.offer(false, on: saved)
        #expect(!vault.mayOffer(saved) && vault.mayOffer(opened) == !same)
    }

    /// Keys that hand out one pair but claim the public half of another person.
    private nonisolated struct SwappedKeys: LoginKeys {
        let honest = FakeLoginKeys()
        func create() throws -> (handle: Data, publicKey: Data) {
            (try honest.create().handle, try honest.create().publicKey)
        }
        func publicKey(of handle: Data) throws -> Data { try honest.publicKey(of: handle) }
        func open(_ encapsulated: Data, handle: Data, reason: String) async throws -> SymmetricKey {
            try await honest.open(encapsulated, handle: handle, reason: reason)
        }
        func verify(_ reason: String) async -> Bool { true }
    }

    /// Nothing may be sealed for a key that Plume didn't create.
    @Test func refusesSubstitutedKey() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = LoginFile(space: space, directory: folder, cipher: cipher, keys: SwappedKeys())
        #expect(await LoginVault(file: first).save("marsh wren", name: "robin", site: "birds.example"))
        let bytes = try Data(contentsOf: path)
        #expect(await !LoginVault(file: file()).save("night heron", name: "wren", site: "birds.example"))
        #expect(try Data(contentsOf: path) == bytes)
    }

    /// A whole pair from somewhere else is as bad as a single half.
    @Test func refusesReplacedPair() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(await LoginVault(file: file()).save("marsh wren", name: "robin", site: "birds.example"))
        let vault = LoginVault(file: file())
        await vault.prepare()
        try DecisionReceipt.record(Data("another pair".utf8), key: "logins.key." + space.uuidString)
        #expect(await !vault.save("night heron", name: "wren", site: "birds.example"))
        let robin = try #require(vault.logins.first)
        #expect(await vault.password(for: robin) == "marsh wren")
        // Removing everything starts again with a new pair.
        #expect(await vault.erase())
        #expect(await vault.save("night heron", name: "wren", site: "birds.example"))
    }

    /// Damage or another space's file must fail without destroying what is on disk.
    @Test func keepsUnreadableFile() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(await LoginVault(file: file()).save("marsh wren", name: "robin", site: "birds.example"))
        let other = UUID()
        let moved = folder.appending(path: other.uuidString + ".logins")
        try FileManager.default.copyItem(at: path, to: moved)
        await #expect(throws: (any Error).self) { try await file(other).contents() }

        var bytes = try Data(contentsOf: path)
        bytes[bytes.count / 2] ^= 1
        try bytes.write(to: path)
        let vault = LoginVault(file: file())
        await vault.prepare()
        #expect(vault.failed && !vault.ready && !vault.mayOffer("birds.example"))
        #expect(await !vault.save("night heron", name: "robin", site: "birds.example"))
        #expect(try Data(contentsOf: path) == bytes)
        #expect(await vault.erase())
        #expect(vault.ready && !vault.failed && !FileManager.default.fileExists(atPath: path.path))
    }

    @Test func remembersChoices() async {
        defer { try? FileManager.default.removeItem(at: folder) }
        let vault = LoginVault(file: file())
        #expect(!vault.mayOffer("birds.example"))
        await vault.prepare()
        #expect(vault.mayOffer("birds.example"))
        await vault.offer(false, on: "birds.example")
        #expect(!vault.mayOffer("birds.example") && vault.mayOffer("stars.example"))
        await vault.offer(false)
        let again = LoginVault(file: file())
        await again.prepare()
        #expect(!again.offers && again.never == ["birds.example"])
        for password in ["", String(repeating: "a", count: LoginFile.longest + 1)] {
            #expect(await !again.save(password, name: "robin", site: "birds.example"))
        }
    }

    @Test func removesOneLogin() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let vault = LoginVault(file: file())
        #expect(await vault.save("marsh wren", name: "robin", site: "birds.example"))
        #expect(await vault.save("night heron", name: "wren", site: "birds.example"))
        let robin = try #require(vault.logins.first)
        await vault.remove(robin)
        #expect(vault.logins.map(\.name) == ["wren"])
        #expect(await vault.password(for: robin) == nil)
    }
}
