import CoreGraphics
import Foundation
import Testing
@testable import Plume

#if os(macOS)
    import AppKit
#else
    // plume-allow: An empty picture for tests. SwiftUI has none to build.
    import UIKit
#endif

extension PlatformImage {
    /// A small picture for tests that only care whether there is one.
    static var fixture: PlatformImage {
        #if os(macOS)
            PlatformImage(size: CGSize(width: 32, height: 24))
        #else
            PlatformImage()
        #endif
    }
}

/// Expects the mark that makes the Mac check a downloaded file before it opens.
///
/// iPhone and iPad have no such mark, because a file never opens as an app there.
///
/// - Parameters:
///   - file: A finished download.
///   - location: The test line that asked.
/// - Throws: An error when the file can’t be read.
func expectDownloadMark(on file: URL, at location: SourceLocation = #_sourceLocation) throws {
    #if os(macOS)
        let values = try file.resourceValues(forKeys: [.quarantinePropertiesKey])
        #expect(values.quarantineProperties?.isEmpty == false, sourceLocation: location)
    #endif
}

extension WindowRegistry {
    /// A complete list of windows.
    ///
    /// - Parameter ids: The windows, or none in a space without saved tabs.
    /// - Returns: A list that nobody lost.
    nonisolated static func windows(_ ids: [UUID]) -> Self { Self(ids.map(\.uuidString) + [shared]) }
}

/// Waits until something is true, for a limited time.
///
/// A plain loop would hang the whole test run when a change stops the awaited event. This stops the one test that
/// waited, and it also stops when the test is cancelled.
///
/// - Parameters:
///   - limit: The longest wait.
///   - location: The test line that asked.
///   - condition: What must become true.
/// - Throws: A failed requirement after the limit, or a cancellation.
@MainActor func settle(
    within limit: Duration = .seconds(10), at location: SourceLocation = #_sourceLocation, _ condition: () -> Bool
) async throws {
    let deadline = ContinuousClock.now + limit
    var turns = 0
    while !condition(), .now < deadline {
        try Task.checkCancellation()
        // Most events need only a few turns. After that, waiting must not keep a processor busy.
        turns += 1
        if turns < 200 { await Task.yield() } else { try await Task.sleep(for: .milliseconds(5)) }
    }
    try #require(condition(), "Nothing happened within \(limit).", sourceLocation: location)
}
