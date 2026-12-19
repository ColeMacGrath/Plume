import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A user-selected pin image reduced to a fixed square of sRGB pixels without file metadata.
nonisolated struct PinArtwork: Codable, Equatable, Sendable {
    private static let side = 32
    private static let limit = 8 * 1024 * 1024
    private static let format = CGImageAlphaInfo.premultipliedLast.rawValue
    private let pixels: Data
    /// A shared display bitmap created without decoding remote compressed files.
    let image: CGImage

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.pixels == rhs.pixels }

    private init?(_ data: Data) {
        let side = Self.side
        // The provider owns exactly one 32 × 32 RGBA plane and the optional decode pointer is nil.
        guard data.count == side * side * 4, let provider = CGDataProvider(data: data as CFData),
            let space = CGColorSpace(name: CGColorSpace.sRGB),
            let image = unsafe CGImage(
                width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4,
                space: space, bitmapInfo: CGBitmapInfo(rawValue: Self.format), provider: provider,
                decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        self.image = image
        pixels = data
    }

    /// Rejects all sizes other than one complete thumbnail.
    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        guard let value = Self(try container.decode(Data.self)) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid pin thumbnail")
        }
        self = value
    }

    /// Saves only the redrawn pixels.
    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(pixels)
    }

    /// Opens a single user-selected local file for the duration of the read.
    ///
    /// - Parameter file: A file picker result. No bookmark or path is retained.
    /// - Returns: A bounded thumbnail or nil for unavailable, oversized or invalid input.
    @concurrent static func load(_ file: URL) async -> Self? {
        guard file.isFileURL, !Task.isCancelled else { return nil }
        let scoped = file.startAccessingSecurityScopedResource()
        defer { if scoped { file.stopAccessingSecurityScopedResource() } }
        guard let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
            info.isRegularFile == true, info.isSymbolicLink == false, let size = info.fileSize,
            (1...limit).contains(size),
            let handle = try? FileHandle(forReadingFrom: file)
        else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: size + 1), data.count == size else { return nil }
        return await thumbnail(data)
    }

    /// Rasterizes a bounded PNG, JPEG or HEIC and discards the original container.
    ///
    /// - Parameter data: Untrusted input of at most eight MiB.
    /// - Returns: A centered thumbnail or nil on cancellation or decoding failure.
    @concurrent static func thumbnail(_ data: Data) async -> Self? {
        guard !data.isEmpty, data.count <= limit, !Task.isCancelled,
            let source = CGImageSourceCreateWithData(
                data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
            let type = CGImageSourceGetType(source) as String?,
            [UTType.png, .jpeg, .heic].contains(where: { $0.identifier == type }),
            CGImageSourceGetCount(source) == 1,
            let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = info[kCGImagePropertyPixelWidth] as? Int,
            let height = info[kCGImagePropertyPixelHeight] as? Int,
            (1...8192).contains(width), (1...8192).contains(height), width * height <= 24_000_000
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: side,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let icon = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary), !Task.isCancelled,
            let space = CGColorSpace(name: CGColorSpace.sRGB)
        else { return nil }
        let bitmap = unsafe CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: space,
            bitmapInfo: format)
        guard let bitmap else { return nil }
        bitmap.clear(CGRect(x: 0, y: 0, width: side, height: side))
        bitmap.draw(
            icon,
            in: CGRect(
                x: (side - icon.width) / 2, y: (side - icon.height) / 2, width: icon.width, height: icon.height))
        guard let bytes = bitmap.makeImage()?.dataProvider?.data as Data? else { return nil }
        return Self(bytes)
    }
}
