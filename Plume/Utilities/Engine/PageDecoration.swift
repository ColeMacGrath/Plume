import CoreGraphics
import Foundation
import ImageIO
import Observation
import UniformTypeIdentifiers

/// A tab's in-memory caption and small picture, never evidence of identity.
@Observable final class PageDecoration {
    /// The temporary theme of the last finished document, held only in memory.
    var hue: PageHue?
    /// A bounded single line, or nil to show the authority.
    private(set) var title: String?
    /// A small raster supplied by the document, or nil for a local symbol.
    private(set) var icon: CGImage?
    /// Receives a cacheable icon once it belongs to this page.
    @ObservationIgnored var onReusableIcon: ((CGImage) -> Void)?
    /// A cacheable, confirmed site image available when the user pins this tab later.
    @ObservationIgnored private(set) var reusableIcon: CGImage?
    @ObservationIgnored private var decoding: Task<Void, Never>?

    /// Returns a page caption shared by the sidebar and start page.
    ///
    /// - Parameters:
    ///   - title: The cleaned, bounded page title, if already available.
    ///   - site: The validated authority, unchanged for navigation and accessibility hints.
    /// - Returns: A page name or a local site label when the title is absent or an address.
    static func caption(title: String?, site: String) -> String {
        if let title, !title.isEmpty, !isAddress(title, site: site) { return title }
        let host = site.dropFirst(site.hasPrefix("www.") ? 4 : 0)
        // Keep network literals, explicit ports and ambiguous hosts distinguishable.
        let labels = host.split(separator: ".")
        guard !host.contains(":"), labels.count == 2, !host.hasPrefix("xn--"),
            let label = labels.first, let first = label.first
        else { return String(host) }
        if host == "youtube.com" { return "YouTube" }
        return first.uppercased() + label.dropFirst()
    }

    private static func isAddress(_ title: String, site: String) -> Bool {
        if title == site { return true }
        let prefix = title.prefix(8).lowercased()
        // plume-allow: Compare title text only so an HTTP address is never used as the site name.
        return prefix == "https://" || prefix.hasPrefix("http://")
    }

    /// Chooses a single display letter when a page lacks a usable site image.
    ///
    /// - Parameters:
    ///   - title: A cleaned, bounded page title.
    ///   - site: The validated authority, if this is a website.
    /// - Returns: The first title letter or a site initial, or nil for a local page.
    static func initial(title: String?, site: String?) -> String? {
        guard let site, !site.isEmpty else { return nil }
        let host = site.dropFirst(site.hasPrefix("www.") ? 4 : 0)
        let caption = title.flatMap { isAddress($0, site: site) ? nil : $0 }
        guard let letter = caption?.first(where: { $0.isLetter }) ?? host.first else { return nil }
        return String(letter.uppercased().prefix(1))
    }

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
        hue = nil
        reusableIcon = nil
        icon = nil
        rename(nil)
    }

    /// Starts one bounded decode for the current document.
    ///
    /// - Parameters:
    ///   - encoded: The bounded Base64 payload of a PNG or icon file.
    ///   - decoded: Receives a current, valid thumbnail for possible reuse.
    func display(_ encoded: String, decoded: @escaping (CGImage) -> Void = { _ in }) {
        decoding?.cancel()
        decoding = Task { [weak self] in
            let picture = await Self.thumbnail(encoded)
            guard !Task.isCancelled else { return }
            self?.reusableIcon = nil
            self?.icon = picture
            self?.decoding = nil
            if self != nil, let picture { decoded(picture) }
        }
    }

    /// Displays a previously validated thumbnail without a second decode.
    ///
    /// - Parameter image: A fresh image from this space.
    func reuse(_ image: CGImage) {
        decoding?.cancel()
        decoding = nil
        icon = image
        markReusable(image)
    }

    /// Offers the current image to the pin after its response permits reuse.
    ///
    /// - Parameter image: The validated thumbnail, ignored if navigation changed it.
    func markReusable(_ image: CGImage) {
        guard icon === image else { return }
        reusableIcon = image
        onReusableIcon?(image)
    }

    /// Redraws thumbnail pixels into a fresh PNG without keeping the original file or its metadata.
    ///
    /// - Parameter image: A small decoded icon.
    /// - Returns: At most 4 KiB of PNG, or nil if the input or output exceeds the budget.
    @concurrent static func savedIcon(_ image: CGImage) async -> Data? {
        guard image.width <= 54, image.height <= 54 else { return nil }
        for side in [54, 28] {
            guard !Task.isCancelled else { return nil }
            let scale = min(1, Double(side) / Double(max(image.width, image.height)))
            let width = max(1, Int(Double(image.width) * scale))
            let height = max(1, Int(Double(image.height) * scale))
            let bitmap = unsafe CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            guard let bitmap else { return nil }
            let rect = CGRect(x: 0, y: 0, width: width, height: height)
            bitmap.clear(rect)
            bitmap.draw(image, in: rect)
            let data = NSMutableData()
            guard let picture = bitmap.makeImage(),
                let output = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
            else { return nil }
            CGImageDestinationAddImage(output, picture, nil)
            guard CGImageDestinationFinalize(output) else { return nil }
            if data.length <= 4096 { return data as Data }
        }
        return nil
    }

    /// Decodes a single small PNG or one bounded icon representation without fetching an address or drawing on the main actor.
    ///
    /// - Parameter encoded: At most 64 KiB of Base64 text.
    /// - Returns: A raster no larger than 54 pixels per side, or nil for malformed or excessive input.
    @concurrent static func thumbnail(_ encoded: String) async -> CGImage? {
        guard !Task.isCancelled, encoded.utf8.count <= 65536, let data = Data(base64Encoded: encoded),
            !data.isEmpty
        else { return nil }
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
            let score = abs(max(width, height) - 54)
            if score < distance {
                best = index
                distance = score
            }
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 54,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, best, options as CFDictionary)
    }
}
