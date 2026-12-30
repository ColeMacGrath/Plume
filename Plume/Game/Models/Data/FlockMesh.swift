import simd

/// The triangles of one solid, worked out in code.
///
/// There are no model files.
nonisolated struct FlockMesh {
    /// The surface of a part.
    ///
    /// The raw value is the case that `Flock.metal` handles.
    enum Paint: Float {
        /// Wet ink in the color of the instance.
        case ink = 0
        /// The white of an eye.
        case white
        /// A pupil, a brow or a mouth.
        case dark
        /// A smooth painted surface in the color of the instance.
        case board
        /// Cut stone.
        case stone
        /// The vane of a feather, from blue to orange.
        case plume
        /// A blade of grass.
        case grass
        /// Letter paper.
        case paper
        /// The quill of a feather.
        case quill
        /// The path that everything stands on.
        case path
        /// The ground beside the path.
        case meadow
    }

    /// One corner. `Flock.metal` reads the same two rows.
    struct Corner {
        /// The place, and the raw value of a ``Paint``.
        var place: SIMD4<Float>
        /// The direction of the surface, and how far along the part this corner is.
        var facing: SIMD4<Float>
    }

    /// The corners of every part.
    private(set) var corners: [Corner] = []
    /// Three numbers for each triangle.
    private(set) var indices: [UInt16] = []

    /// Adds a bent sheet or a closed body.
    ///
    /// - Parameters:
    ///   - paint: The surface.
    ///   - rows: The steps from bottom to top.
    ///   - columns: The steps around.
    ///   - middle: A place inside, which decides where outside is.
    ///   - shape: Returns the place for two numbers from 0 to 1, first around and then upward.
    mutating func add(
        _ paint: Paint, rows: Int, columns: Int, around middle: SIMD3<Float>,
        shape: (Float, Float) -> SIMD3<Float>
    ) {
        let first = corners.count
        guard first + (rows + 1) * (columns + 1) < Int(UInt16.max) else { return }
        for row in 0...rows {
            for column in 0...columns {
                let u = Float(column) / Float(columns), v = Float(row) / Float(rows)
                let place = shape(u, v)
                let step: Float = 0.01
                let side = shape(u + step, v) - shape(u - step, v)
                let rise = shape(u, min(v + step, 1)) - shape(u, max(v - step, 0))
                var facing = cross(side, rise)
                let outward = place - middle
                // A pole has no side, so it faces straight away from the middle.
                if length_squared(facing) < 1e-12 { facing = outward }
                if dot(facing, outward) < 0 { facing = -facing }
                facing = length_squared(facing) > 0 ? normalize(facing) : SIMD3(0, 1, 0)
                corners.append(Corner(place: SIMD4(place, paint.rawValue), facing: SIMD4(facing, v)))
            }
        }
        for row in 0..<rows {
            for column in 0..<columns {
                let a = UInt16(first + row * (columns + 1) + column), b = a + UInt16(columns + 1)
                indices += [a, a + 1, b, b, a + 1, b + 1]
            }
        }
    }

    /// Adds a ball, which can be stretched.
    ///
    /// - Parameters:
    ///   - paint: The surface.
    ///   - middle: The middle.
    ///   - radius: The radius in each direction.
    ///   - detail: The steps from bottom to top. A small one is enough for small balls.
    mutating func ball(_ paint: Paint, at middle: SIMD3<Float>, radius: SIMD3<Float>, detail: Int = 8) {
        add(paint, rows: detail, columns: detail + detail / 2, around: middle) { u, v in
            let turn = u * 2 * Float.pi, rise = v * Float.pi
            return middle + radius * SIMD3(cos(turn) * sin(rise), -cos(rise), sin(turn) * sin(rise))
        }
    }

    /// Adds a box with sharp edges.
    ///
    /// - Parameters:
    ///   - paint: The surface.
    ///   - middle: The middle.
    ///   - half: Half of the size in each direction.
    ///   - turn: The rotation toward the viewer in radians.
    ///   - shade: The brightness of a painted surface, where 1 is full.
    mutating func box(
        _ paint: Paint, at middle: SIMD3<Float>, half: SIMD3<Float>, turn: Float = 0, shade: Float = 1
    ) {
        let axes: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)] = [
            ([1, 0, 0], [0, 1, 0], [0, 0, 1]), ([0, 1, 0], [0, 0, 1], [1, 0, 0]), ([0, 0, 1], [1, 0, 0], [0, 1, 0]),
        ]
        func turned(_ p: SIMD3<Float>) -> SIMD3<Float> {
            SIMD3(p.x * cos(turn) - p.y * sin(turn), p.x * sin(turn) + p.y * cos(turn), p.z)
        }
        for (normal, right, up) in axes {
            for side: Float in [-1, 1] {
                let first = UInt16(corners.count)
                for (r, t): (Float, Float) in [(-1, -1), (1, -1), (-1, 1), (1, 1)] {
                    let place = middle + turned((normal * side + right * r + up * t) * half)
                    corners.append(
                        Corner(place: SIMD4(place, paint.rawValue), facing: SIMD4(turned(normal * side), shade)))
                }
                indices += [first, first + 1, first + 2, first + 2, first + 1, first + 3]
            }
        }
    }
}
