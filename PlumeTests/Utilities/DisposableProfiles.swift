import Foundation
import Synchronization
import Testing

@testable import Plume

/// Deletes the saved Chromium profiles of a test, however it ends.
///
/// A test takes a profile with ``make()``. Whatever it didn’t delete itself goes after its last line, also when a
/// requirement failed or the test was cancelled. Only profiles made here are touched.
struct DisposableProfiles: SuiteTrait, TestTrait, TestScoping {
    private final class Names: Sendable {
        let kept = Mutex<[UUID]>([])
    }

    @TaskLocal private static var names: Names?

    var isRecursive: Bool { true }

    func provideScope(
        for test: Test, testCase: Test.Case?, performing function: @concurrent @Sendable () async throws -> Void
    ) async throws {
        guard testCase != nil else { return try await function() }
        let names = Names()
        let result: Result<Void, any Error>
        do { result = .success(try await Self.$names.withValue(names) { try await function() }) } catch {
            result = .failure(error)
        }
        let left = names.kept.withLock { $0 }
        if !left.isEmpty {
            // A task of its own, because a cancelled test could not wait for the engine.
            let erased = await Task { await Self.discard(left) }.value
            #expect(erased, "A disposable profile is still on this Mac.")
        }
        try result.get()
    }

    /// Names a new saved profile that belongs to the running test.
    ///
    /// - Returns: An identity that no real space has.
    static func make() -> UUID {
        let id = UUID()
        names?.kept.withLock { $0.append(id) }
        return id
    }

    /// Deletes profiles after the engine exits, because Chromium keeps an opened one until then.
    ///
    /// - Parameter spaces: Profiles from ``make()``.
    /// - Returns: Whether all of them are gone.
    @MainActor static func discard(_ spaces: [UUID]) async -> Bool {
        await ChromiumEngine.shared.finish(within: .seconds(10))
        var erased = true
        for space in spaces {
            if await ChromiumEngine.shared.erase(space: space.uuidString) {
                names?.kept.withLock { kept in kept.removeAll { $0 == space } }
            } else {
                erased = false
            }
        }
        return erased
    }
}

extension Trait where Self == DisposableProfiles {
    /// Deletes the saved Chromium profiles that a test leaves behind.
    static var disposableProfiles: Self { Self() }
}
