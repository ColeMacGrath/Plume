import SwiftUI

extension ShelfPin {
    /// A local symbol for an offline example, if one exists.
    var example: (symbol: String, tint: Int)? {
        #if DEBUG
            switch site {
            case "mail.example": return ("envelope", 0)
            case "calendar.example": return ("calendar", 1)
            case "music.example": return ("music.note", 2)
            case "maps.example": return ("mappin.circle", 3)
            case "stays.example": return ("house", 4)
            case "trains.example": return ("tram", 5)
            case "films.example": return ("film", 6)
            case "weather.example": return ("sun.max", 7)
            default: break
            }
        #endif
        return nil
    }

    /// A stable fallback color for the pin and its transition.
    var color: Color {
        let seed = site.utf8.prefix(48).reduce(0) { ($0 &* 31) &+ Int($1) }
        return Theme.shelfTiles[example?.tint ?? Int(seed.magnitude % UInt(Theme.shelfTiles.count))]
    }

    /// Estimates the dominant visible icon color from a tiny sRGB sample.
    ///
    /// Transparent pixels contribute nothing, and vivid colors have more weight than neutral ones.
    /// - Returns: The representative color of the heaviest RGB bucket, or the stable local fallback.
    var backdrop: Color {
        guard let image, let sample = Self.dominantColor(image) else { return color }
        return sample
    }

    /// Computes one small, memory-only histogram at the beginning of a flight.
    /// - Parameter image: A bounded thumbnail already cleared for the shelf.
    /// - Returns: A representative color, or nil if the raster has no visible sample.
    static func dominantColor(_ image: CGImage) -> Color? {
        let side = 16
        guard image.width <= 54, image.height <= 54, let space = CGColorSpace(name: CGColorSpace.sRGB) else {
            return nil
        }
        let bitmap = unsafe CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: space,
            bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let bitmap else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: side, height: side)
        bitmap.clear(bounds)
        bitmap.draw(image, in: bounds)
        guard let bytes = bitmap.makeImage()?.dataProvider?.data as Data?, bytes.count == side * side * 4 else {
            return nil
        }
        var buckets: [Int: (weight: Double, red: Double, green: Double, blue: Double)] = [:]
        for offset in stride(from: 0, to: bytes.count, by: 4) {
            let alpha = Double(bytes[offset + 3])
            guard alpha >= 32 else { continue }
            let red = min(1, Double(bytes[offset]) / alpha)
            let green = min(1, Double(bytes[offset + 1]) / alpha)
            let blue = min(1, Double(bytes[offset + 2]) / alpha)
            let chroma = max(red, green, blue) - min(red, green, blue)
            let weight = alpha * (1 + 2 * chroma)
            let key = Int(red * 7) * 64 + Int(green * 7) * 8 + Int(blue * 7)
            let old = buckets[key, default: (0, 0, 0, 0)]
            buckets[key] = (
                old.weight + weight, old.red + red * weight,
                old.green + green * weight, old.blue + blue * weight
            )
        }
        guard
            let winner = buckets.max(by: {
                $0.value.weight == $1.value.weight ? $0.key < $1.key : $0.value.weight < $1.value.weight
            })?.value
        else { return nil }
        return Color(
            .sRGB, red: winner.red / winner.weight, green: winner.green / winner.weight,
            blue: winner.blue / winner.weight)
    }
}
