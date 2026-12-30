import CoreGraphics
import simd

/// The camera above and behind the flock.
///
/// It always sees the same length of path. A narrow window moves it back until the whole width fits, and a wide window
/// simply shows more of the meadow.
nonisolated struct FlockCamera: Equatable {
    /// Where the camera is.
    let eye: SIMD3<Float>
    /// Turns a place in the scene into a place in the whole view.
    let matrix: simd_float4x4
    /// Half of the width of the path at the flock's line, in points.
    let half: CGFloat

    private static let height: Float = 5.7
    private static let back: Float = 4.5
    private static let pitch: Float = 0.646
    /// The tangent of half of the vertical angle of view.
    private static let opening: Float = 0.344
    /// Half of the width that has to fit, including the curbs.
    private static let margin: Float = 1.2

    /// Aims the camera at one part of a view.
    ///
    /// - Parameters:
    ///   - room: The part of the view that shows the path from the flock to the horizon.
    ///   - size: The size of the whole view, which the scene fills beyond the room.
    init(room: CGRect, size: CGSize) {
        let width = Float(max(room.width, 1)), tall = Float(max(room.height, 1))
        let down = sin(Self.pitch), ahead = cos(Self.pitch)
        let reach = (Self.height * down + Self.back * ahead) * Self.opening
        let scale = max(1, Self.margin / (reach * width / tall))
        eye = SIMD3(0, Self.height * scale, -Self.back * scale)
        half = CGFloat(tall / 2 / (reach * scale))

        let forward = SIMD3<Float>(0, -down, ahead), up = SIMD3<Float>(0, ahead, down)
        let near: Float = 3, far: Float = 60
        // From the room to the whole view.
        let full = SIMD2(Float(max(size.width, 1)), Float(max(size.height, 1)))
        let zoom = SIMD2(width, tall) / full
        let shift = SIMD2(Float(room.midX) / full.x * 2 - 1, 1 - Float(room.midY) / full.y * 2)
        let across = SIMD4<Float>(zoom.x / (Self.opening * width / tall), 0, 0, 0)
        let upward = SIMD4(up * zoom.y / Self.opening, -dot(up, eye) * zoom.y / Self.opening)
        let depth = SIMD4(forward, -dot(forward, eye))
        let distance = depth * (far / (far - near)) - SIMD4(0, 0, 0, near * far / (far - near))
        matrix = simd_float4x4(rows: [across + depth * shift.x, upward + depth * shift.y, distance, depth])
    }
}
