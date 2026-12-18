import CoreGraphics
import Foundation
import ImageIO
import Observation
import UniformTypeIdentifiers

/// A tab's in-memory caption and small picture, never evidence of identity.
@Observable final class PageDecoration {
    /// A bounded single line, or nil to show the authority.
    private(set) var title: String?
    /// A small raster supplied by the document, or nil for a local symbol.
    private(set) var icon: CGImage?
    @ObservationIgnored private var decoding: Task<Void, Never>?

    /// Replaces the caption without invalidating other tabs.
    ///
    /// - Parameter value: The current title, possibly containing direction overrides or controls.
    func rename(_ value: String?) {
        var line = String.UnicodeScalarView()
        let invalid = CharacterSet.controlCharacters.union(.newlines)
        for scalar in (value ?? "").unicodeScalars.prefix(160) {
            if !invalid.contains(scalar) { line.append(scalar) }
        }
        let text = String(line).trimmingCharacters(in: .whitespacesAndNewlines)
        let next = text.isEmpty ? nil : text
        if title != next { title = next }
    }

    /// Cancels stale work before the next document can inherit the old picture.
    func clear() {
        decoding?.cancel()
        decoding = nil
        icon = nil
        rename(nil)
    }

    /// Starts one bounded decode for the current document.
    ///
    /// - Parameter encoded: The Base64 payload of an inline PNG.
    func display(_ encoded: String) {
        decoding?.cancel()
        decoding = Task { [weak self] in
            let picture = await Self.thumbnail(encoded)
            guard !Task.isCancelled else { return }
            self?.icon = picture
            self?.decoding = nil
        }
    }

    /// Decodes a single small PNG without fetching an address or drawing on the main actor.
    ///
    /// - Parameter encoded: At most 64 KiB of Base64 text.
    /// - Returns: A raster no larger than 54 pixels per side, or nil for malformed or excessive input.
    @concurrent static func thumbnail(_ encoded: String) async -> CGImage? {
        guard !Task.isCancelled, encoded.utf8.count <= 65536, let data = Data(base64Encoded: encoded),
            data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]),
            let source = CGImageSourceCreateWithData(
                data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
            CGImageSourceGetType(source) as String? == UTType.png.identifier, CGImageSourceGetCount(source) == 1,
            let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = info[kCGImagePropertyPixelWidth] as? Int,
            let height = info[kCGImagePropertyPixelHeight] as? Int,
            (1...512).contains(width), (1...512).contains(height), !Task.isCancelled
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 54,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
