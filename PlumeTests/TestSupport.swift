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
