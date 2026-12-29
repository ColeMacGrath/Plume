import Foundation
import Testing
@testable import Plume

/// Checks what the app leaves behind on an iPhone or iPad.
struct TouchLaunchTests {
    /// A new iPhone would receive sealed files without their key and could never open them.
    @Test func `The device backup leaves the sealed files out`() async throws {
        // The app does this before it opens any storage.
        let launch = TouchLaunch()
        await launch.open()
        #expect(launch.sessions != nil && launch.leavesBackups)
        #expect(try isExcluded(.applicationSupportDirectory))
    }

    /// iPadOS can restore several windows at once, while the storage is still opening.
    @Test func `Every window gets the same spaces, even if the first one closes meanwhile`() async throws {
        let (hold, release) = AsyncStream.makeStream(of: Void.self)
        var count = 0
        let launch = TouchLaunch {
            count += 1
            for await _ in hold { break }
            return WindowSessions()
        }
        let first = Task { await launch.open() }
        try await settle { count != 0 }
        let second = Task { await launch.open() }
        await Task.yield()
        first.cancel()
        #expect(launch.sessions == nil)
        release.yield()
        let shared = await second.value
        #expect(await first.value === shared && launch.sessions === shared)
        #expect(await launch.open() === shared && count == 1)
    }

    private func isExcluded(_ folder: URL) throws -> Bool {
        var folder = folder
        folder.removeAllCachedResourceValues()
        return try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true
    }

    @Test func `A missing or replaced folder is excluded again, and a refusal is reported`() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let folder = root.appending(path: "Sealed", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        for _ in 0..<2 {
            #expect(await TouchLaunch.keepOutOfBackups(folder))
            #expect(try isExcluded(folder))
            try FileManager.default.removeItem(at: folder)
        }
        // A file in its place leaves no folder to exclude.
        try Data([1]).write(to: folder)
        #expect(await !TouchLaunch.keepOutOfBackups(folder.appending(path: "Inside", directoryHint: .isDirectory)))
    }
}
