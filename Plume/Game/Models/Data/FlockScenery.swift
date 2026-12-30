/// Everything beside the path.
///
/// It is arranged once and only slides, so it costs no work between frames.
nonisolated enum FlockScenery {
    /// The distance after which the scenery repeats.
    ///
    /// The game's travel wraps at the same distance.
    static let period: Float = 4

    /// The solids that never move.
    static var fixed: [(FlockSolid, [FlockInstance])] {
        let origin = FlockInstance(x: 0, z: 0, size: 1)
        return [(.meadow, [origin]), (.path, [origin])]
    }

    /// The solids that slide with the path, for one period repeated until the mist.
    static var sliding: [(FlockSolid, [FlockInstance])] {
        var random = FlockRandom(seed: 11)
        var tufts: [FlockInstance] = [], pebbles: [FlockInstance] = [], flowers: [FlockInstance] = []
        let petals: [UInt32] = [0xffffff, 0xffb84a, 0xff7fb5, 0xb7a0ff]
        for index in 0..<190 {
            let side: Float = index.isMultiple(of: 2) ? -1 : 1
            // Dense beside the path and thinner toward the edge of a wide window.
            let away = Float.random(in: 0...1, using: &random)
            let x = side * (1.24 + away * away * 7)
            let z = Float.random(in: 0..<period, using: &random)
            var plant = FlockInstance(
                x: x, y: -0.27, z: z, size: .random(in: 0.3...0.62, using: &random) * (1 + away * 0.6))
            plant.pose.x = .random(in: 0...6.28, using: &random)
            plant.tint.x = .random(in: 0...1, using: &random)
            switch index % 13 {
            case 0:
                plant.place.w *= 0.6
                plant.tint = SIMD4(0.72, 0.74, 0.74, 1)
                pebbles.append(plant)
            case 1, 2:
                let tint = petals[Int.random(in: 0..<petals.count, using: &random)]
                flowers.append(FlockInstance(x: x, y: -0.27, z: z, size: 0.5, tint: tint))
            default: tufts.append(plant)
            }
        }
        return [(.tuft, repeated(tufts)), (.pebble, repeated(pebbles)), (.flower, repeated(flowers))]
    }

    private static func repeated(_ part: [FlockInstance]) -> [FlockInstance] {
        (-1...4).flatMap { turn in
            part.map { item in
                var item = item
                item.place.z += Float(turn) * period
                return item
            }
            // Behind the camera or lost in the mist, wherever the path is.
            .filter { $0.place.z > -1.5 && $0.place.z < 14.5 + period }
        }
    }
}
