import simd

/// One solid, number or glow in the scene. `Flock.metal` reads the same three rows.
nonisolated struct FlockInstance {
    /// The place across the path, the height, the distance from the flock's line and the size.
    var place: SIMD4<Float>
    /// The turn to the side, the lean, the squash and how brightly it flashes.
    ///
    /// A digit uses them for its index, its backward lean and its width instead, and a plain bar has the index -1. The
    /// first one of a drop from the flock is its length.
    var pose = SIMD4<Float>.zero
    /// The color in sRGB and the opacity.
    var tint = SIMD4<Float>(1, 1, 1, 1)

    /// Places something in the scene.
    ///
    /// - Parameters:
    ///   - x: The place across the path.
    ///   - y: The height above the path.
    ///   - z: The distance from the flock's line.
    ///   - size: The size, where 1 is half of the width of the path.
    ///   - tint: The color as six hexadecimal digits.
    init(x: Float, y: Float = 0, z: Float, size: Float, tint: UInt32 = 0xffffff) {
        place = SIMD4(x, y, z, size)
        self.tint = SIMD4(Self.color(tint), 1)
    }

    private static func color(_ value: UInt32) -> SIMD3<Float> {
        SIMD3(Float((value >> 16) & 255), Float((value >> 8) & 255), Float(value & 255)) / 255
    }
}
