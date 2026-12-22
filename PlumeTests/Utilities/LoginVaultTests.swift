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
