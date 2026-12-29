import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Encodes a copy of a visible page.
nonisolated enum PagePicture {
    /// The most bytes one picture may have, which leaves room for its text form in the engine’s reply.
    static let limit = 20 << 20

    /// Encodes a picture without blocking the interface.
    ///
    /// - Parameters:
    ///   - image: The copied page.
    ///   - png: Whether to keep every pixel. JPEG is smaller.
    ///   - quality: JPEG quality from 0 to 1.
    /// - Returns: The file’s bytes without any metadata, or nil when encoding fails or the result is too large.
    @concurrent static func encode(_ image: CGImage, png: Bool, quality: Double) async -> Data? {
        let data = NSMutableData()
        let type = png ? UTType.png : UTType.jpeg
        guard let output = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(
            output, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(output), data.length <= limit else { return nil }
        return data as Data
    }

    /// Encodes a picture as the answer to an extension’s request, without blocking the interface.
    ///
    /// - Parameters:
    ///   - image: The copied page.
    ///   - png: Whether to keep every pixel. JPEG is smaller.
    ///   - quality: JPEG quality from 0 to 1.
    /// - Returns: A JSON object whose `value` is the picture as a data address, or nil when encoding fails.
    @concurrent static func reply(_ image: CGImage, png: Bool, quality: Double) async -> Data? {
        guard let data = await encode(image, png: png, quality: quality) else { return nil }
        // Base64 has no character that JSON would escape.
        var reply = Data(#"{"value":"data:image/\#(png ? "png" : "jpeg");base64,"#.utf8)
        reply.append(data.base64EncodedData())
        reply.append(Data(#""}"#.utf8))
        return reply
    }
}
