/// One blot of ink on its way to the flock.
nonisolated struct FlockBlot: Codable, Equatable {
    /// The place across the sheet, from -1 at the left edge to 1 at the right edge.
    var x: Float
    /// The distance from the flock's line.
    var distance: Float
    /// The hits it still takes.
    var health: Int
    /// The hits it took when it appeared, which also decides its size.
    let strength: Int
    /// Whether this is the large blot that ends a wave.
    let isBoss: Bool
    /// How brightly it still flashes from the last hit, from 0 to 1.
    var hurt: Float = 0
    /// The seconds for which wet paint still slows it.
    var wet: Float = 0
    /// How fast a blast still throws it back, in distance per second.
    var push: Float = 0
    /// The seconds since the large blot began to jump at the flock, or zero while it walks.
    var swing: Float = 0

    /// Where the large blot stops and starts to jump.
    static let stand: Float = 1.25
    /// The seconds from one jump to the next.
    static let swingTime: Float = 1.3
    /// The second of a jump at which it lands on the flock.
    static let landing: Float = 0.85

    /// Half of its width, in the units of ``x``.
    var radius: Float { isBoss ? 0.36 : 0.055 + min(Float(strength), 12) * 0.004 }
}

/// Something in the right lane that is worth shooting at.
nonisolated struct FlockPrize: Codable, Equatable {
    /// What the prize gives.
    enum Kind: Codable {
        /// Adds feathers to the flock, or takes them while its number is negative.
        case gate
        /// Brings the next tool once its seal is broken, and makes the flock write faster for a moment.
        case letter
    }

    /// What the prize gives.
    let kind: Kind
    /// The distance from the flock's line.
    var distance: Float
    /// The feathers a gate gives, or the hits a letter still takes.
    var value: Int
    /// The hits that haven't yet added up to one more feather.
    var progress = 0
}

/// One drop of ink written by the flock.
nonisolated struct FlockShot: Equatable {
    /// The place across the sheet, from -1 to 1.
    var x: Float
    /// The distance from the flock's line.
    var distance: Float
    /// What wrote it, which decides what it does to ink.
    var tool = FlockTool.quill
    /// The way a ball still has to go, across and along the sheet.
    var way = SIMD2<Float>.zero
    /// The seconds that a ball still flies.
    var flight: Float = 0
    /// The hits it can still give.
    ///
    /// A shot goes on until it has none left.
    var power: Int
}

/// The mark that a blot leaves for a moment.
nonisolated struct FlockSplash: Equatable {
    /// The place across the sheet, from -1 to 1.
    let x: Float
    /// The distance from the flock's line.
    let distance: Float
    /// Half of the width it grows to.
    let radius: Float
    /// Whether it is the blast of a ball instead of ink.
    var isBlast = false
    /// The seconds since it appeared.
    var age: Float = 0
}

/// A feather that was knocked out of the flock and drifts away.
nonisolated struct FlockFall: Equatable {
    /// The seconds until it is gone.
    static let time: Float = 1.1

    /// Where it was hit, across the sheet.
    let x: Float
    /// Decides its direction, so every feather takes its own way.
    let turn: Float
    /// The seconds since it was hit.
    var age: Float = 0
}
