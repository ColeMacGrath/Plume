import Compression
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XPC

/// Turns a picture from a website into raw pixels inside a separate, sandboxed process.
///
/// No files, URLs or security scopes cross XPC.
nonisolated enum ImageDecoder {
    private static let side = 112
    private static let pinSide = 192
    private static let limit = 8 * 1024 * 1024

    /// Decodes one picture and frees everything it needed.
    ///
    /// - Parameter request: The kind of picture and its untrusted bytes.
    /// - Returns: Its size and pixels, or an empty answer for a picture that isn’t acceptable.
    static func answer(_ request: XPCDictionary) -> XPCDictionary {
        autoreleasepool { decode(request) ?? XPCDictionary() }
    }

    private static func decode(_ request: XPCDictionary) -> XPCDictionary? {
        guard let kind: String = request["kind"],
            let object: xpc_object_t = request["data"], unsafe xpc_get_type(object) == XPC_TYPE_DATA
        else { return nil }
        let count = xpc_data_get_length(object)
        let cap: Int
        let maximum: Int
        let decoder: (Data) -> CGImage?
        switch kind {
        case "pin": (cap, maximum, decoder) = (limit, pinSide, pin)
        case "packedPin":
            guard (1...side * side * 4).contains(count), let source = unsafe xpc_data_get_bytes_ptr(object)
            else { return nil }
            return unsafe unpack(Data(bytes: source, count: count))
        case "icon": (cap, maximum, decoder) = (49_152, side, icon)
        case "preview": (cap, maximum, decoder) = (524_288, 360, preview)
        default: return nil
        }
        guard (1...cap).contains(count), let bytes = unsafe xpc_data_get_bytes_ptr(object),
            let image = unsafe decoder(Data(bytes: bytes, count: count)),
            (1...maximum).contains(image.width), (1...maximum).contains(image.height),
            let space = CGColorSpace(name: CGColorSpace.sRGB)
        else { return nil }
        let width = kind == "pin" ? pinSide : image.width
        let height = kind == "pin" ? pinSide : image.height
        guard
            let bitmap = unsafe CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        bitmap.clear(CGRect(x: 0, y: 0, width: width, height: height))
        let scale = kind == "pin" ? CGFloat(pinSide) / CGFloat(max(image.width, image.height)) : 1
        let w = CGFloat(image.width) * scale
        let h = CGFloat(image.height) * scale
        bitmap.interpolationQuality = .high
        bitmap.draw(image, in: CGRect(x: (CGFloat(width) - w) / 2, y: (CGFloat(height) - h) / 2, width: w, height: h))
        guard let pixels = unsafe bitmap.data else { return nil }
        var reply = XPCDictionary()
        reply["width"] = width
        reply["height"] = height
        withExtendedLifetime(bitmap) {
            reply.withUnsafeUnderlyingDictionary {
                unsafe xpc_dictionary_set_data($0, "pixels", pixels, width * height * 4)
            }
        }
        return reply
    }

    // Accept one exact RGBA plane. Read one extra byte to detect oversized output.
    private static func unpack(_ data: Data) -> XPCDictionary? {
        let size = pinSide * pinSide * 4
        var position = 0
        do {
            let filter = try InputFilter(.decompress, using: .lzfse) { count -> Data? in
                let next = min(position + count, data.count)
                defer { position = next }
                return position < next ? data[position..<next] : nil
            }
            var pixels = Data()
            while let block = try filter.readData(ofLength: size + 1 - pixels.count), !block.isEmpty {
                guard block.count <= size - pixels.count else { return nil }
                pixels.append(block)
            }
            guard pixels.count == size else { return nil }
            var reply = XPCDictionary()
            reply["width"] = pinSide
            reply["height"] = pinSide
            reply.withUnsafeUnderlyingDictionary { dictionary in
                unsafe pixels.withUnsafeBytes { buffer in
                    if let bytes = buffer.baseAddress {
                        unsafe xpc_dictionary_set_data(dictionary, "pixels", bytes, size)
                    }
                }
            }
            return reply
        } catch {
            return nil
        }
    }

    private static func pin(_ data: Data) -> CGImage? {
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
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: pinSide,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private static func icon(_ data: Data) -> CGImage? {
        let png = data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10])
        guard
            png || (data.count >= 22 && data.starts(with: [0, 0, 1, 0]) && (1...8).contains(data[4]) && data[5] == 0),
            let source = CGImageSourceCreateWithData(
                data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
            CGImageSourceGetType(source) as String? == (png ? UTType.png.identifier : UTType.ico.identifier)
        else { return nil }
        let count = CGImageSourceGetCount(source)
        guard count == (png ? 1 : Int(data[4])) else { return nil }
        var best = 0
        var distance = Int.max
        for index in 0..<count {
            guard !Task.isCancelled,
                let info = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
                let width = info[kCGImagePropertyPixelWidth] as? Int,
                let height = info[kCGImagePropertyPixelHeight] as? Int,
                (1...512).contains(width), (1...512).contains(height)
            else { return nil }
            // Prefer downsampling the smallest adequate frame over stretching a tiny favicon.
            let size = max(width, height)
            let score = size >= side ? size - side : 512 + side - size
            if score < distance {
                best = index
                distance = score
            }
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: side,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, best, options as CFDictionary)
    }

    private static func preview(_ data: Data) -> CGImage? {
        guard !Task.isCancelled, data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]),
            let source = CGImageSourceCreateWithData(
                data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
            CGImageSourceGetType(source) as String? == UTType.png.identifier, CGImageSourceGetCount(source) == 1,
            let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = info[kCGImagePropertyPixelWidth] as? Int, (1...360).contains(width),
            let height = info[kCGImagePropertyPixelHeight] as? Int, (1...360).contains(height)
        else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }
}
