import Foundation
import Testing
@testable import Plume

/// Checks what the app leaves behind on an iPhone or iPad.
struct TouchLaunchTests {
    /// A new iPhone would receive sealed files without their key and could never open them.
    @Test func `The device backup leaves the sealed files out`() async throws {
        let deadline = ContinuousClock.now + .seconds(20)
        func isExcluded() throws -> Bool {
            var folder = URL.applicationSupportDirectory
            folder.removeAllCachedResourceValues()
            return try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true
        }
        // The app does this a moment after it opens, so it never slows the start.
        while try !isExcluded(), .now < deadline { try await Task.sleep(for: .milliseconds(100)) }
        #expect(try isExcluded())
    }
}
