import simd

/// Every solid of the game.
///
/// Standing solids have their feet at zero, face the viewer and are about one unit tall.
nonisolated enum FlockSolid: Int, CaseIterable {
    /// A blot of ink with eyes and feet.
    case blot
    /// The same blot with fewer triangles, for the distance.
    case farBlot
    /// The large blot that ends a wave.
    case boss
    /// A feather of the flock.
    case feather
    /// Vane, who leads the flock.
    case vane
    /// The board of a gate.
    case board
    /// A sealed letter.
    case letter
    /// A fountain pen, held forward.
    case pen
    /// A broad brush, held forward.
    case brush
    /// A short barrel of ink, held forward.
    case cannon
    /// A drop of ink in the air.
    case drop
    /// The path, its curbs and the rail between the lanes.
    case path
    /// The ground on both sides.
    case meadow
    /// A tuft of grass.
    case tuft
    /// A stone beside the path.
    case pebble
    /// A small flower.
    case flower

    /// Whether the solid throws a shadow.
    ///
    /// Grass would cost the most and show the least.
    var throwsShadow: Bool { self != .tuft && self != .meadow && self != .pebble && self != .flower }

    /// The triangles of the solid.
    var mesh: FlockMesh {
        var mesh = FlockMesh()
        switch self {
        case .blot: mesh.addBlot(detail: 12)
        case .farBlot: mesh.addBlot(detail: 6)
        case .boss: mesh.addBoss()
        case .feather: mesh.addFeather(detail: 8)
        case .vane:
            mesh.addFeather(detail: 14)
            mesh.addFace()
        case .board: mesh.addBoard()
        case .letter: mesh.addLetter()
        case .pen: mesh.addPen()
        case .brush: mesh.addBrush()
        case .cannon: mesh.addCannon()
        case .drop: mesh.ball(.ink, at: .zero, radius: SIMD3(repeating: 1), detail: 5)
        case .path: mesh.addPath()
        case .meadow: mesh.box(.meadow, at: [0, -0.45, 9], half: [16, 0.2, 14])
        case .tuft: mesh.addTuft()
        case .pebble: mesh.ball(.stone, at: [0, 0.1, 0], radius: [0.5, 0.32, 0.4], detail: 6)
        case .flower: mesh.addFlower()
        }
        return mesh
    }
}

nonisolated extension FlockMesh {
    /// Adds a standing drop of ink with a small point on top.
    fileprivate mutating func addBlot(detail: Int) {
        add(.ink, rows: detail, columns: detail + 4, around: [0, 0.42, 0]) { u, v in
            let turn = u * 2 * Float.pi, rise = v * Float.pi
            let top = max(-cos(rise), 0)
            let radius = 0.47 * sin(rise) * (1 - 0.28 * top * top)
            return SIMD3(cos(turn) * radius, 0.42 - 0.40 * cos(rise) + 0.20 * top * top * top, sin(turn) * radius)
        }
        let isFine = detail > 6
        for side: Float in [-1, 1] {
            ball(.white, at: [0.17 * side, 0.52, -0.36], radius: [0.13, 0.15, 0.10], detail: isFine ? 7 : 4)
            ball(.dark, at: [0.15 * side, 0.50, -0.44], radius: [0.065, 0.08, 0.045], detail: isFine ? 5 : 3)
            guard isFine else { continue }
            ball(.ink, at: [0.2 * side, 0.05, -0.08], radius: [0.15, 0.08, 0.2], detail: 5)
        }
    }

    /// Adds the large blot with arms, horns and a cross face.
    fileprivate mutating func addBoss() {
        addBlot(detail: 18)
        for side: Float in [-1, 1] {
            ball(.ink, at: [0.53 * side, 0.50, -0.03], radius: [0.17, 0.17, 0.17], detail: 8)
            ball(.ink, at: [0.63 * side, 0.30, -0.13], radius: [0.13, 0.20, 0.14], detail: 8)
            ball(.ink, at: [0.64 * side, 0.12, -0.20], radius: [0.16, 0.14, 0.17], detail: 8)
            box(.dark, at: [0.18 * side, 0.70, -0.40], half: [0.14, 0.03, 0.05], turn: 0.42 * side)
            // Horns of thrown-up ink.
            add(.ink, rows: 6, columns: 8, around: [0.24 * side, 0.85, 0]) { u, v in
                let turn = u * 2 * Float.pi, radius = 0.10 * (1 - v) * (1 + 0.3 * v)
                return SIMD3(
                    (0.22 + 0.16 * v * v) * side + cos(turn) * radius, 0.72 + 0.36 * v, sin(turn) * radius)
            }
        }
        ball(.dark, at: [0, 0.31, -0.43], radius: [0.15, 0.055, 0.05], detail: 6)
    }

    /// Adds a plump feather that stands on its quill.
    fileprivate mutating func addFeather(detail: Int) {
        ball(.quill, at: [0, 0.14, 0], radius: [0.03, 0.16, 0.03], detail: 5)
        add(.plume, rows: detail, columns: detail, around: [0.03, 0.55, 0]) { u, v in
            let turn = u * 2 * Float.pi
            let width = sin(Float.pi * pow(v, 0.78))
            // Flat sides and a thin edge, bent a little like a real one.
            let edge = cos(turn), body = sin(turn)
            return SIMD3(
                edge * width * 0.215 + 0.10 * v * v, 0.17 + 0.83 * v,
                body * width * 0.13 * (1 - 0.35 * abs(edge)) + 0.05 * v * v)
        }
    }

    /// Adds Vane's eyes and cheeks.
    fileprivate mutating func addFace() {
        for side: Float in [-1, 1] {
            ball(.white, at: [0.02 + 0.075 * side, 0.52, -0.10], radius: [0.058, 0.072, 0.045], detail: 8)
            ball(.dark, at: [0.02 + 0.07 * side, 0.515, -0.137], radius: [0.03, 0.038, 0.02], detail: 6)
        }
        ball(.white, at: [0.02, 0.40, -0.125], radius: [0.035, 0.012, 0.02], detail: 5)
    }

    /// Adds a board between two posts.
    fileprivate mutating func addBoard() {
        box(.board, at: [0, 0.27, 0], half: [0.43, 0.19, 0.03])
        for edge: Float in [-1, 1] {
            box(.board, at: [0, 0.27 + 0.19 * edge, 0], half: [0.45, 0.022, 0.045], shade: 0.62)
            box(.board, at: [0.44 * edge, 0.25, 0], half: [0.028, 0.27, 0.05], shade: 0.5)
            ball(.board, at: [0.44 * edge, 0.54, 0], radius: [0.045, 0.045, 0.05], detail: 6)
        }
    }

    /// Adds a thick envelope with a wax seal.
    fileprivate mutating func addLetter() {
        box(.paper, at: [0, 0.29, 0], half: [0.36, 0.25, 0.07])
        for side: Float in [-1, 1] {
            box(.board, at: [0.17 * side, 0.41, -0.072], half: [0.20, 0.008, 0.006], turn: 0.56 * side)
        }
        ball(.board, at: [0, 0.28, -0.075], radius: [0.10, 0.10, 0.035], detail: 10)
    }

    /// Adds a round body along the direction of writing.
    ///
    /// - Parameters:
    ///   - paint: The surface.
    ///   - ends: Where it begins and ends, away from the viewer.
    ///   - radii: The radius at both ends.
    ///   - detail: The steps around.
    fileprivate mutating func tube(
        _ paint: Paint, ends: (Float, Float), radii: (Float, Float), detail: Int = 8
    ) {
        add(paint, rows: 2, columns: detail, around: [0, 0, (ends.0 + ends.1) / 2]) { u, v in
            let turn = u * 2 * Float.pi, radius = radii.0 + (radii.1 - radii.0) * v
            return SIMD3(cos(turn) * radius, sin(turn) * radius, ends.0 + (ends.1 - ends.0) * v)
        }
    }

    /// Adds a pen with a golden nib.
    fileprivate mutating func addPen() {
        tube(.board, ends: (-0.45, 0.15), radii: (0.075, 0.105))
        ball(.board, at: [0, 0, -0.45], radius: [0.075, 0.075, 0.06], detail: 4)
        tube(.quill, ends: (0.15, 0.2), radii: (0.115, 0.115))
        tube(.quill, ends: (0.2, 0.55), radii: (0.085, 0.008))
    }

    /// Adds a brush with a wide tip.
    fileprivate mutating func addBrush() {
        tube(.paper, ends: (-0.55, 0.05), radii: (0.04, 0.07))
        tube(.stone, ends: (0.05, 0.2), radii: (0.09, 0.12))
        ball(.board, at: [0, 0, 0.33], radius: [0.17, 0.085, 0.22], detail: 6)
    }

    /// Adds a barrel with two bands and a dark mouth.
    fileprivate mutating func addCannon() {
        ball(.board, at: [0, 0, -0.25], radius: [0.17, 0.17, 0.15], detail: 6)
        tube(.board, ends: (-0.25, 0.42), radii: (0.17, 0.13), detail: 10)
        tube(.quill, ends: (-0.12, -0.04), radii: (0.185, 0.18), detail: 10)
        tube(.quill, ends: (0.36, 0.46), radii: (0.165, 0.165), detail: 10)
        ball(.dark, at: [0, 0, 0.44], radius: [0.12, 0.12, 0.03], detail: 5)
    }

    /// Adds the ground of the game.
    ///
    /// The rail ends before the flock, which has to change lanes there.
    fileprivate mutating func addPath() {
        box(.path, at: [0, -0.15, 9], half: [1.04, 0.15, 14])
        for side: Float in [-1, 1] { box(.stone, at: [1.09 * side, -0.08, 9], half: [0.055, 0.2, 14]) }
        box(.stone, at: [0, 0.04, 12.6], half: [0.018, 0.05, 10])
        box(.stone, at: [0, 0.07, 2.6], half: [0.035, 0.09, 0.05])
    }

    /// Adds six bent blades.
    fileprivate mutating func addTuft() {
        for blade in 0..<6 {
            let turn = Float(blade) * 2.4, tall = 0.65 + 0.35 * sin(Float(blade) * 5.1)
            let side = SIMD3<Float>(cos(turn), 0, sin(turn)), out = SIMD3<Float>(-sin(turn), 0, cos(turn))
            add(.grass, rows: 3, columns: 1, around: out * -4 + [0, -2, 0]) { u, v in
                let bend = v * v * 0.55
                return side * ((u - 0.5) * 0.13 * (1 - v * v)) + out * (0.06 + bend)
                    + [0, tall * (v - 0.25 * v * v * v), 0]
            }
        }
    }

    /// Adds a stem with five petals.
    fileprivate mutating func addFlower() {
        add(.grass, rows: 3, columns: 4, around: [0, 0.3, 0]) { u, v in
            SIMD3(cos(u * 2 * Float.pi) * 0.02, v * 0.62, sin(u * 2 * Float.pi) * 0.02)
        }
        for petal in 0..<5 {
            let turn = Float(petal) * 2 * Float.pi / 5
            ball(.board, at: [cos(turn) * 0.13, 0.64, sin(turn) * 0.13], radius: [0.1, 0.035, 0.1], detail: 4)
        }
        ball(.quill, at: [0, 0.66, 0], radius: [0.07, 0.045, 0.07], detail: 4)
    }
}
