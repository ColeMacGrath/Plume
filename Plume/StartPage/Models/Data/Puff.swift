import Foundation

/// The cloud that a removed pin leaves behind, like the one in the Dock.
///
/// One cloud covers the icon, breaks into four, then into small puffs that drift apart and shrink away. Every shape depends only
/// on the progress, so the drawing needs no state and no pictures.
nonisolated struct Puff: Equatable, Sendable {
    /// How long the cloud lasts, in seconds.
    static let seconds = 0.5
    /// How many pieces the cloud breaks into.
    static let count = 21
    /// The farthest any piece and its shadow get from the middle, in cloud radii.
    static let reach = 1.65

    /// Four numbers for each piece, from back to front: its center, its radius, all in cloud radii, and its turn.
    let pieces: [Float]
    /// How visible the cloud is.
    let opacity: Double
    /// How visible the icon inside the cloud still is.
    let icon: Double

    /// Works out the cloud at one moment.
    ///
    /// - Parameter progress: 0 when the pin is let go and 1 when nothing is left, clamped outside that interval.
    init(progress: Double) {
        let now = progress.isFinite ? min(1, max(0, progress)) : 1
        func part(_ start: Double, _ end: Double) -> Double { min(1, max(0, (now - start) / (end - start))) }
        func settle(_ value: Double) -> Double { 1 - pow(1 - value, 3) }
        // The same scatter every time is easier to tune, and nobody sees two clouds at once.
        func scatter(_ index: Int, _ salt: Double) -> Double {
            let value = sin(Double(index + 1) * 12.9898 + salt * 78.233) * 43758.5453
            return value - floor(value)
        }

        let bloom = settle(part(0, 0.16))
        let split = settle(part(0.12, 0.6))
        let spread = settle(part(0.24, 1))
        opacity = 1 - part(0.9, 1)
        icon = 1 - part(0, 0.12)

        pieces = (0..<Self.count).flatMap { index -> [Float] in
            // Four large pieces make the first cloud whole. The small ones come out from behind them.
            let large = index >= Self.count - 5 && index < Self.count - 1
            // The last piece rounds off the middle and is gone before the four part.
            guard index < Self.count - 1 else {
                let size = 0.5 * (0.55 + 0.45 * bloom) * (1 - part(0.14, 0.34))
                return [-0.04, 0.05, Float(size), 1.1]
            }
            let place = large ? index - Self.count + 5 : index % 4
            let side = (x: place % 2 == 0 ? -1.0 : 1.0, y: place < 2 ? -1.0 : 1.0)
            let life = large ? 0.86 + 0.1 * scatter(index, 1) : 0.66 + 0.34 * scatter(index, 1)
            let age = min(1, now / life)
            let angle = 2 * .pi * (Double(index / 4) + 0.7 * scatter(index, 5)) / 4 + Double(place)
            let far = large ? 0.06 : 0.16 + 0.22 * scatter(index, 6)
            let own = (x: cos(angle) * far, y: sin(angle) * far)
            let start = 0.55 + 0.45 * bloom
            let quarter = 0.3 + 0.2 * split
            let reach = start + (large ? 0.6 : 1.1 + 0.7 * scatter(index, 2)) * spread
            // Small pieces start anywhere between the middle and the edge, and everything leans a little.
            let nearness = large ? 0.94 : 0.45 + 0.75 * scatter(index, 7)
            let flat = side.x * quarter * start * nearness + own.x * reach
            let tall = side.y * quarter * start * nearness * 0.94 + own.y * reach
            let x = flat * cos(0.24) - tall * sin(0.24)
            let y = flat * sin(0.24) + tall * cos(0.24) - 0.08 * spread
            let full = large ? 0.52 + 0.06 * scatter(index, 3) : 0.24 + 0.12 * scatter(index, 3)
            let shrink = large ? 1 - 0.3 * split - 0.32 * spread : 1 - 0.2 * split
            let radius = full * start * shrink * pow(1 - age, large ? 0.8 : 0.55)
            return [Float(x), Float(y), Float(radius), Float(scatter(index, 4) * 2 * .pi)]
        }
    }

    /// The pieces in points, the form that the shader reads.
    ///
    /// - Parameter radius: The cloud’s radius in points.
    /// - Returns: The same numbers with only the turns unchanged.
    func scaled(by radius: Float) -> [Float] {
        pieces.enumerated().map { $0 % 4 == 3 ? $1 : $1 * radius }
    }
}
