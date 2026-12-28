import CoreGraphics
import Foundation

/// A user-selected pin image reduced to a fixed square of sRGB pixels without file metadata.
nonisolated struct PinArtwork: Codable, Equatable, Sendable {
    private static let side = 32
    private static let limit = 8 * 1024 * 1024
    private static let format = CGImageAlphaInfo.premultipliedLast.rawValue
    private let pixels: Data
    /// An older or incompressible picture’s 112 × 112 raster in raw pixels.
    let detail: Data?
    /// A losslessly compressed 192 × 192 RGBA plane, mutually exclusive with the older raster.
    let packed: Data?
    /// A shared display bitmap made from checked pixels, initially the thumbnail for a packed record.
    let image: CGImage

    /// A sharper copy must update the window even when the small pixels match.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.pixels == rhs.pixels && lhs.detail == rhs.detail && lhs.packed == rhs.packed
    }

    /// Stored resolution, even while the sandbox is preparing the picture.
    var resolution: Int {
        if packed != nil { return IsolatedImage.pinSide }
        return detail == nil ? Self.side : IsolatedImage.iconSide
    }

    /// Returns the same choice without its optional detail, or nil if the bitmap cannot be created.
    var compact: Self? { resolution == Self.side ? self : Self(pixels) }

    /// Compares image edits independently of a device losing or gaining the optional pixels.
    /// - Parameters:
    ///   - first: The current picture, if any.
    ///   - second: The picture from the acknowledged revision.
    /// - Returns: True for matching thumbnails unless the same resolution contains different pixels.
    static func sameChoice(_ first: Self?, _ second: Self?) -> Bool {
        first?.pixels == second?.pixels && (first?.resolution != second?.resolution || first == second)
    }

    /// Keeps the sharper image only when both copies represent the same thumbnail.
    /// - Parameter other: The same pin’s artwork from another record.
    /// - Returns: The matching higher-resolution copy if available, otherwise this image.
    func preferringDetail(from other: Self?) -> Self {
        guard let other, pixels == other.pixels else { return self }
        if other.resolution > resolution { return other }
        return image.width < other.image.width && self == other ? other : self
    }

    private init?(_ data: Data, detail: Data? = nil, packed: Data? = nil, display: CGImage? = nil) {
        guard data.count == Self.side * Self.side * 4,
            packed == nil || (detail == nil && (1...IsolatedImage.pinBudget).contains(packed?.count ?? 0)),
            let image = display ?? Self.bitmap(detail ?? data, side: detail == nil ? Self.side : IsolatedImage.iconSide)
        else { return nil }
        self.image = image
        self.detail = detail
        self.packed = packed
        pixels = data
    }

    private static func bitmap(_ data: Data, side: Int) -> CGImage? {
        guard data.count == side * side * 4, let provider = CGDataProvider(data: data as CFData),
            let space = CGColorSpace(name: CGColorSpace.sRGB),
            let image = unsafe CGImage(
                width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4,
                space: space, bitmapInfo: CGBitmapInfo(rawValue: Self.format), provider: provider,
                decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        return image
    }

    /// Restores a display plane while keeping the portable thumbnail as a fallback.
    /// - Parameter data: Untrusted raw RGBA pixels from the same saved pin.
    /// - Returns: The original thumbnail when the extra plane has the wrong size.
    func restoringDetail(_ data: Data) -> Self {
        Self(pixels, detail: data) ?? self
    }

    /// Attaches one size-checked representation to this thumbnail without opening compressed data.
    /// - Parameters:
    ///   - detail: Legacy raw display pixels.
    ///   - packed: A bounded LZFSE stream for the separate image helper.
    /// - Returns: Nil for conflicting or out-of-bounds data.
    func restoring(detail: Data?, packed: Data?) -> Self? {
        if detail == nil && packed == nil { return self }
        return Self(pixels, detail: detail, packed: packed)
    }

    /// Expands the stored picture only in the isolated image service.
    /// - Returns: A ready picture, or nil if the helper rejected or could not process the data.
    @concurrent func expanded() async -> Self? {
        guard let packed, image.width != IsolatedImage.pinSide else { return self }
        guard let display = await IsolatedImage.packedPin.image(packed) else { return nil }
        return Self(pixels, packed: packed, display: display)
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
        guard let plane = await IsolatedImage.pin.decode(data), !Task.isCancelled,
            let image = bitmap(plane.bytes, side: IsolatedImage.pinSide),
            let pixels = resized(image, side: side)
        else { return nil }
        // Compress only the cleared, redrawn pixels. A noisy photograph may not fit at full size.
        if let packed = try? (plane.bytes as NSData).compressed(using: .lzfse) as Data,
            packed.count <= IsolatedImage.pinBudget
        {
            return Self(pixels, packed: packed, display: image)
        }
        guard let smaller = resized(image, side: IsolatedImage.iconSide) else { return nil }
        return Self(pixels, detail: smaller)
    }

    private static func resized(_ image: CGImage, side: Int) -> Data? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = unsafe CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                space: space, bitmapInfo: format)
        else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: side, height: side)
        context.clear(bounds)
        context.interpolationQuality = .high
        context.draw(image, in: bounds)
        return context.makeImage()?.dataProvider?.data as Data?
    }
}
