import Foundation
import Testing

@testable import Plume

/// Checks that only Plume can turn a protected switch, with a preference file of each test’s own.
@MainActor struct SealedSwitchTests {
    private let suite = "SealedSwitchTests." + UUID().uuidString

    private func fixture(safe: Bool) throws -> (SealedSwitch, UserDefaults) {
        let defaults = try #require(UserDefaults(suiteName: suite))
        return (SealedSwitch(key: "fixture.switch", safe: safe, defaults: defaults, scope: suite), defaults)
    }

    @Test(arguments: [true, false])
    func `A missing choice uses the safe position and a saved one stays`(safe: Bool) throws {
        let (saved, defaults) = try fixture(safe: safe)
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(saved.read() == safe)
        for value in [!safe, safe, !safe] {
            saved.write(value)
            #expect(saved.read() == value)
        }
    }

    @Test func `A choice changed deleted or put back from outside doesn’t count`() throws {
        let (saved, defaults) = try fixture(safe: true)
        defer { defaults.removePersistentDomain(forName: suite) }
        let name = "protected.fixture.switch"
        saved.write(false)
        let off = try #require(defaults.data(forKey: name))
        saved.write(true)
        // An older sealed value is genuine, but no longer the last one.
        defaults.set(off, forKey: name)
        #expect(saved.read())
        saved.write(false)
        var changed = try #require(defaults.data(forKey: name))
        changed[changed.endIndex - 1] ^= 1
        defaults.set(changed, forKey: name)
        #expect(saved.read())
        // Deleting the sealed value must not bring the plain one of an earlier version back to life.
        defaults.removeObject(forKey: name)
        defaults.set(false, forKey: "fixture.switch")
        #expect(saved.read())
    }

    @Test func `A plain choice from an earlier version counts once`() throws {
        let (saved, defaults) = try fixture(safe: true)
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: "fixture.switch")
        #expect(!saved.read())
        #expect(defaults.object(forKey: "fixture.switch") == nil)
        #expect(!saved.read())
        saved.write(true)
        defaults.set(false, forKey: "fixture.switch")
        #expect(saved.read())
    }

    #if !PLUME_STORE
        @Test func `Encrypted address lookups start off and tell the engine about a change`() throws {
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            var used: [Bool] = []
            let saved = SealedSwitch(key: "fixture.dns", safe: false, defaults: defaults, scope: suite)
            let lookups = SecureDNS(saved: saved) { used.append($0) }
            #expect(!lookups.enabled && used.isEmpty)
            lookups.enabled = true
            lookups.enabled = true
            #expect(used == [true] && SecureDNS(saved: saved) { _ in }.enabled)
            lookups.enabled = false
            #expect(used == [true, false] && !SecureDNS(saved: saved) { _ in }.enabled)
        }
    #endif
}
