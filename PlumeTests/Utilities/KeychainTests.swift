import Foundation
import Security
import Synchronization
import Testing

@testable import Plume

/// Moves made-up items between two pretend keychains, with every kind of interruption.
struct KeychainTests {
    private struct Broken: Error {}

    /// A keychain in memory that can fail at a chosen step.
    private nonisolated final class Pretend: KeychainItems {
        private struct State {
            var items: [String: Data]
            var writes: Int?
            var locked = false
            var deaf = false
        }
        private let state: Mutex<State>

        /// - Parameters:
        ///   - items: The first contents.
        ///   - writes: How many writes work before every other one fails, or nil for no limit.
        init(_ items: [String: Data] = [:], writes: Int? = nil) {
            state = Mutex(State(items: items, writes: writes))
        }

        var items: [String: Data] { state.withLock { $0.items } }
        func lock(_ locked: Bool) { state.withLock { $0.locked = locked } }
        func repair() { state.withLock { $0.writes = nil } }
        /// Makes every deletion fail.
        func keep(_ deaf: Bool) { state.withLock { $0.deaf = deaf } }

        func read(_ account: String) throws -> Data? {
            try state.withLock {
                guard !$0.locked else { throw Broken() }
                return $0.items[account]
            }
        }

        func write(_ data: Data, for account: String) throws {
            try state.withLock {
                guard !$0.locked, $0.writes != 0 else { throw Broken() }
                $0.writes = $0.writes.map { $0 - 1 }
                $0.items[account] = data
            }
        }

        func remove(_ account: String) throws {
            try state.withLock {
                guard !$0.locked, !$0.deaf else { throw Broken() }
                $0.items[account] = nil
            }
        }

        func accounts() throws -> [String] {
            try state.withLock {
                guard !$0.locked else { throw Broken() }
                return Array($0.items.keys)
            }
        }
    }

    /// The earlier keychain as macOS treats a request that names none, where a deletion also reaches the new one.
    private nonisolated struct Leaky: KeychainItems {
        let own: Pretend
        let other: Pretend
        /// Whether reading and listing reach the new keychain too.
        let shows: Bool

        func read(_ account: String) throws -> Data? {
            if let data = try own.read(account) { return data }
            return shows ? try other.read(account) : nil
        }
        func write(_ data: Data, for account: String) throws { try own.write(data, for: account) }
        func remove(_ account: String) throws {
            try own.remove(account)
            try other.remove(account)
        }
        func accounts() throws -> [String] {
            Array(Set(try own.accounts() + (shows ? other.accounts() : [])))
        }
    }

    private let name = "Plume synthetic " + UUID().uuidString
    private let robin = Data("robin".utf8)
    private let wren = Data("wren".utf8)

    private func keychain(
        _ earlier: any KeychainItems, _ current: Pretend?, permanent: Bool = false, moves: Bool = true
    ) -> Keychain {
        Keychain.relaunch(name)
        return Keychain(name: name, earlier: earlier, current: current, permanent: permanent, moves: moves)
    }

    @Test func `Items move once and the earlier copy goes one launch later`() throws {
        let earlier = Pretend(["a": robin, "b": wren]), current = Pretend()
        let first = keychain(earlier, current)
        #expect(try first.read("a") == robin)
        #expect(earlier.items.count == 2)
        try first.write(wren, for: "a")
        #expect(earlier.items["a"] == robin)
        #expect(try first.accounts().sorted() == ["a", "b"])

        let second = keychain(earlier, current)
        #expect(try second.read("a") == wren)
        #expect(earlier.items.isEmpty)
    }

    @Test func `A program that writes to the earlier keychain changes nothing after the move`() throws {
        let earlier = Pretend(["a": robin]), current = Pretend()
        #expect(try keychain(earlier, current).read("a") == robin)
        _ = try keychain(earlier, current).read("a")
        try earlier.write(wren, for: "a")
        try earlier.write(wren, for: "c")
        let later = keychain(earlier, current)
        #expect(try later.read("a") == robin)
        #expect(try later.read("c") == nil)
    }

    @Test(arguments: 0...2)
    func `An interrupted move loses nothing and starts over`(writes: Int) throws {
        let earlier = Pretend(["a": robin, "b": wren]), current = Pretend(writes: writes)
        let first = keychain(earlier, current)
        #expect(try first.read("a") == robin && first.read("b") == wren)
        // This launch keeps using the earlier copy, also for changes.
        try first.remove("b")
        try first.write(wren, for: "a")
        current.repair()

        let second = keychain(earlier, current)
        #expect(try second.read("a") == wren)
        #expect(try second.read("b") == nil)
        #expect(try second.accounts() == ["a"])
    }

    @Test func `A locked keychain is an error and never an answer`() throws {
        let earlier = Pretend(["a": robin]), current = Pretend()
        #expect(try keychain(earlier, current).read("a") == robin)
        current.lock(true)
        let locked = keychain(earlier, current)
        #expect(throws: Broken.self) { try locked.read("a") }
        current.lock(false)
        #expect(try locked.read("a") == robin)
    }

    @Test func `A key that data depends on keeps its earlier copy until the new one matches`() throws {
        let earlier = Pretend(["a": robin]), current = Pretend()
        _ = try keychain(earlier, current, permanent: true).read("a")
        try current.write(wren, for: "a")
        _ = try keychain(earlier, current, permanent: true).read("a")
        #expect(earlier.items["a"] == robin)
        try current.write(robin, for: "a")
        _ = try keychain(earlier, current, permanent: true).read("a")
        #expect(earlier.items.isEmpty)
    }

    @Test(arguments: [true, false])
    func `The database key survives every launch even if a deletion reaches both keychains`(shows: Bool) throws {
        let current = Pretend()
        let earlier = Leaky(own: Pretend(["a": robin, "b": wren]), other: current, shows: shows)
        for _ in 1...5 {
            let launch = keychain(earlier, current, permanent: true)
            #expect(try launch.read("a") == robin && launch.read("b") == wren)
        }
    }

    @Test func `Receipts and passwords survive when the earlier keychain also shows the new one`() throws {
        let current = Pretend()
        let earlier = Leaky(own: Pretend(["a": robin]), other: current, shows: true)
        for _ in 1...5 { #expect(try keychain(earlier, current).read("a") == robin) }
    }

    @Test func `A lost mark never deletes or replaces the database key`() throws {
        let current = Pretend(["a": robin])
        #expect(try keychain(Pretend(), current, permanent: true).read("a") == robin)
        let other = Pretend(["a": robin])
        _ = try? keychain(Pretend(["a": wren]), other, permanent: true).read("a")
        #expect(other.items["a"] == robin)
    }

    @Test(arguments: [true, false])
    func `Every request to macOS names exactly one keychain`(guarded: Bool) {
        let keychain = MacKeychain(service: name, guarded: guarded)
        for fields in [keychain.query(), keychain.query("a")] {
            #expect(fields[kSecUseDataProtectionKeychain as String] as? Bool == guarded)
        }
    }

    @Test func `A failed deletion is tried again at the next launch`() throws {
        let earlier = Pretend(["a": robin]), current = Pretend()
        _ = try keychain(earlier, current).read("a")
        earlier.keep(true)
        #expect(try keychain(earlier, current).read("a") == robin)
        #expect(earlier.items.count == 1)
        earlier.keep(false)
        _ = try keychain(earlier, current).read("a")
        #expect(earlier.items.isEmpty)
    }

    @Test func `Only the browser moves items and an unsigned copy stays where it was`() throws {
        let earlier = Pretend(["a": robin]), current = Pretend()
        #expect(try keychain(earlier, current, moves: false).read("a") == robin)
        #expect(current.items.isEmpty)
        #expect(try keychain(earlier, nil).read("a") == robin)
        _ = try keychain(earlier, current).read("a")
        // The assistant's process follows the browser once the move counts.
        #expect(try keychain(Pretend(), current, moves: false).read("a") == robin)
    }

    // MARK: Reading ahead

    @Test func `A receipt read ahead answers without the Keychain, and only once it was read ahead`() throws {
        let source = Pretend(["switch.a": robin, "other": wren]), cache = ReceiptCache(source)
        source.lock(true)
        #expect(throws: Broken.self) { try cache.read("switch.a") }
        source.lock(false)
        cache.warm { $0.hasPrefix("switch.") }
        source.lock(true)
        #expect(try cache.read("switch.a") == robin)
        #expect(throws: Broken.self) { try cache.read("other") }
    }

    /// A process that never reads ahead, such as an assistant, must see what the browser changed.
    @Test func `Without reading ahead every read asks the Keychain`() throws {
        let source = Pretend(["switch.a": robin]), cache = ReceiptCache(source)
        #expect(try cache.read("switch.a") == robin)
        try source.write(wren, for: "switch.a")
        #expect(try cache.read("switch.a") == wren)
        try cache.write(robin, for: "switch.a")
        try source.remove("switch.a")
        #expect(try cache.read("switch.a") == nil)
    }

    @Test func `A failed change is never remembered as done`() throws {
        let source = Pretend(["switch.a": robin], writes: 0), cache = ReceiptCache(source)
        cache.warm { _ in true }
        #expect(throws: Broken.self) { try cache.write(wren, for: "switch.a") }
        #expect(try cache.read("switch.a") == robin)
        source.repair()
        try cache.write(wren, for: "switch.a")
        #expect(source.items["switch.a"] == wren)
        source.keep(true)
        #expect(throws: Broken.self) { try cache.remove("switch.a") }
        #expect(try cache.read("switch.a") == wren)
        source.keep(false)
        try cache.remove("switch.a")
        #expect(try cache.read("switch.a") == nil)
        // Reading ahead again must not bring back what was removed here.
        try source.write(robin, for: "switch.b")
        cache.warm { _ in true }
        #expect(try cache.read("switch.a") == nil && cache.read("switch.b") == robin)
    }
}
