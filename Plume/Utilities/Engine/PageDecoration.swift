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

    /// Chooses the first line of the address card, where text could pass for the site’s identity.
    ///
    /// A title naming a host other than the page’s own, or drawing a lock, gives way to the site’s name.
    ///
    /// - Parameters:
    ///   - title: The cleaned, bounded page title, chosen by the page.
    ///   - site: The committed authority.
    /// - Returns: The title when it claims nothing about the address, otherwise the site’s name.
    static func cardTitle(_ title: String?, site: String) -> String {
        let fallback = caption(title: nil, site: site)
        guard let title else { return fallback }
        let host = site.split(separator: ":").first.map { $0.lowercased() } ?? site
        // U+1F50F to U+1F513 are the padlock pictures.
        guard !title.unicodeScalars.contains(where: { (0x1F50F...0x1F513).contains($0.value) }) else { return fallback }
        // Compare what a person sees: no invisible characters, and one dot for all its lookalikes.
        var visible = String.UnicodeScalarView()
        for scalar in title.unicodeScalars where !scalar.properties.isDefaultIgnorableCodePoint {
            let dot = ["\u{2024}", "\u{3002}", "\u{FE52}", "\u{FF0E}", "\u{FF61}"].contains(scalar)
            visible.append(dot ? "." : scalar)
        }
        for match in String(visible).matches(of: /[\p{L}\p{N}\-]+(?:\.[\p{L}\p{N}\-]+)+/) {
            let name = match.output.lowercased()
            // A version number or a time has no letters after its last dot.
            guard name.split(separator: ".").last?.contains(where: \.isLetter) == true else { continue }
            guard host == name || host.hasSuffix("." + name) else { return fallback }
        }
        return caption(title: title, site: site)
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
            if !invalid.contains(scalar), !scalar.properties.isBidiControl { line.append(scalar) }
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
        guard IsolatedImage.fitsIcon(image) else { return nil }
        for side in [IsolatedImage.iconSide, 54, 28]
        where side == IsolatedImage.iconSide || max(image.width, image.height) > side {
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
    /// - Returns: A raster no larger than 112 pixels per side, or nil for malformed or excessive input.
    @concurrent static func thumbnail(_ encoded: String) async -> CGImage? {
        guard !Task.isCancelled, encoded.utf8.count <= 65536, let data = Data(base64Encoded: encoded),
            !data.isEmpty
        else { return nil }
        return await IsolatedImage.icon.image(data)
    }
}
