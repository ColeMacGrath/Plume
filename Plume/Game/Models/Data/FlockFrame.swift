import Foundation

/// Everything that moves in one moment of the game, sorted by what the GPU draws together.
///
/// It keeps its storage between frames, so a running game allocates almost nothing for them.
nonisolated struct FlockFrame {
    /// The most feathers that are drawn.
    ///
    /// A larger flock looks the same and its number tells the rest.
    static let mostFeathers = 64
    /// The most drops of ink in the air at once.
    static let mostDrops = 360
    /// The distance from which blots are drawn with fewer triangles.
    static let detail: Float = 5

    /// The solids of each kind, at the raw value of ``FlockSolid``.
    private(set) var solids: [[FlockInstance]]
    /// Digits and bars, farthest first.
    private(set) var numbers: [FlockInstance] = []
    /// The glowing drops that the flock writes.
    private(set) var shots: [FlockInstance] = []

    /// Creates an empty frame.
    init() { solids = Array(repeating: [], count: FlockSolid.allCases.count) }

    /// Replaces everything with the current state of a game.
    ///
    /// - Parameters:
    ///   - game: The game to draw.
    ///   - isPlaying: Whether the game runs. Vane looks back at the person while it doesn’t.
    ///   - isCalm: Whether to leave out splashes, hopping and flashes, for Reduce Motion.
    mutating func draw(_ game: FlockGame, isPlaying: Bool, isCalm: Bool) {
        for index in solids.indices { solids[index].removeAll(keepingCapacity: true) }
        numbers.removeAll(keepingCapacity: true)
        shots.removeAll(keepingCapacity: true)
        let time = isCalm ? 0 : game.time
        for prize in game.prizes.reversed() { add(prize, next: game.tool.next, at: time) }
        for blot in game.blots { add(blot, toward: game.x, at: time, isCalm: isCalm) }
        if !isCalm { for splash in game.splashes { add(splash) } }
        if !isCalm { for fall in game.falls { add(fall) } }
        for shot in game.shots {
            let drop = shot.tool.drop
            if shot.tool == .cannon {
                add(ball: shot)
                continue
            }
            var glow = FlockInstance(
                x: shot.x, y: 0.15, z: shot.distance, size: drop.width, tint: shot.tool.tint)
            glow.pose.x = drop.length * (game.haste > 0 ? 1.35 : 1)
            shots.append(glow)
        }
        if game.isOver {
            add(lastFeatherOf: game, at: isCalm ? 2.1 : min(game.ending, 2.1))
        } else {
            add(flock: game, at: time, isPlaying: isPlaying, jolt: isCalm ? 0 : game.jolt)
        }
    }

    private mutating func add(_ solid: FlockSolid, _ instance: FlockInstance) {
        solids[solid.rawValue].append(instance)
    }

    private mutating func add(_ blot: FlockBlot, toward flock: Float, at time: Float, isCalm: Bool) {
        if blot.isBoss {
            let size: Float = 0.62
            var body = FlockInstance(x: blot.x, z: blot.distance, size: size, tint: blot.wet > 0 ? 0xc2307c : 0x9c1230)
            body.pose.y = 0.05 * sin(time * 5)
            body.pose.z = 0.04 * sin(time * 10)
            if blot.swing > 0, !isCalm { jump(&body, blot, toward: flock) }
            body.pose.w = isCalm ? 0 : blot.hurt * 0.55
            add(.boss, body)
            let left = Float(blot.health) / Float(max(blot.strength, 1))
            let above = body.place.y + size * 1.28, x = body.place.x, z = body.place.z
            addBar(x: x, y: above, z: z, width: 0.66, tint: 0x0b1b21)
            addBar(x: x - 0.32 * (1 - left), y: above, z: z - 0.01, width: 0.62 * left, tint: 0xff6a2b)
            add(number: blot.health, signed: false, x: x, y: above, z: z - 0.02, size: 0.075)
            return
        }
        // Every blot hops at its own moment.
        let hop = sin(time * 9 + blot.x * 40)
        var body = FlockInstance(
            x: blot.x, y: max(hop, 0) * 0.035 + (isCalm ? 0 : blot.push * 0.12), z: blot.distance,
            size: blot.radius * 3.1,
            tint: blot.wet > 0 ? FlockTool.brush.tint : blot.strength > 1 ? 0xc4122f : 0xe5263d)
        body.pose = SIMD4(blot.x * 0.4, hop * 0.08, min(hop, 0) * 0.12, isCalm ? 0 : blot.hurt)
        add(blot.distance < Self.detail ? .blot : .farBlot, body)
    }

    /// Crouches, leaps onto the flock and jumps back.
    private func jump(_ body: inout FlockInstance, _ blot: FlockBlot, toward flock: Float) {
        let crouch: Float = 0.5, landing = FlockBlot.landing, time = blot.swing
        if time < crouch {
            // It sinks and leans back, so everybody sees it coming.
            let part = time / crouch
            body.pose.z = -0.38 * part * part
            body.place.z += 0.18 * part
            body.place.x += 0.02 * sin(time * 60) * part
        } else if time < landing {
            let part = (time - crouch) / (landing - crouch)
            body.place.x += (flock - blot.x) * part
            body.place.z += 0.18 + (0.15 - 0.18 - blot.distance) * part
            body.place.y = 3.4 * part * (1 - part)
            body.pose.z = 0.3 * (1 - part)
        } else {
            let part = (time - landing) / (FlockBlot.swingTime - landing)
            let back = max(part * 1.4 - 0.4, 0)
            body.place.x += (flock - blot.x) * (1 - back)
            body.place.z += (0.15 - blot.distance) * (1 - back)
            body.place.y = 1.6 * back * (1 - back)
            body.pose.z = -0.45 * max(1 - part * 3, 0)
        }
    }

    /// Draws a ball in its high arc.
    private mutating func add(ball shot: FlockShot) {
        let part = 1 - max(shot.flight, 0) / FlockTool.flight
        let height = 0.35 + 4.4 * part * (1 - part)
        add(.drop, FlockInstance(x: shot.x, y: height, z: shot.distance, size: 0.15, tint: shot.tool.tint))
    }

    /// Throws a lost feather up and lets it drift away.
    private mutating func add(_ fall: FlockFall) {
        let age = fall.age, part = age / FlockFall.time, speed = 0.7 + 0.35 * sin(fall.turn * 5)
        var feather = FlockInstance(
            x: fall.x + cos(fall.turn) * speed * age, y: max(2.6 * age - 2.3 * age * age, 0.02),
            z: 0.1 + sin(fall.turn) * speed * 0.6 * age, size: 0.29 * (1 - part * part))
        feather.pose = SIMD4(fall.turn + age * 9, 0.7 * sin(age * 8 + fall.turn), 0, 0)
        add(.feather, feather)
    }

    /// Lets Vane fly up after the last hit, sway down like a feather and lie down.
    private mutating func add(lastFeatherOf game: FlockGame, at time: Float) {
        let up: Float = 0.45
        var vane = FlockInstance(x: game.x, z: -0.1, size: 0.42)
        if time < up {
            let part = time / up
            vane.place.y = 1.15 * part * (2 - part)
            vane.pose = SIMD4(.pi + 14 * part, 0, 0.15 * (1 - part), 0)
        } else {
            let part = (time - up) / (2.1 - up), sway = sin(part * 9) * (1 - part)
            vane.place.y = 1.15 * (1 - part) + 0.05
            vane.place.x -= game.x * 0.4 * part - 0.32 * sway
            let rest = max(part * 4 - 3, 0)
            let turn = (.pi + 14 - 6 * .pi) * (1 - part)
            vane.pose = SIMD4(turn, 0.7 * sway * (1 - rest) + 2.2 * rest, -0.68 * rest, 0)
        }
        add(.vane, vane)
    }

    private mutating func add(_ prize: FlockPrize, next: FlockTool, at time: Float) {
        switch prize.kind {
        case .gate:
            add(
                .board,
                FlockInstance(x: 0.52, z: prize.distance, size: 1, tint: prize.value < 0 ? 0xd6233f : 0xf5a81c))
            add(number: prize.value, signed: true, x: 0.52, y: 0.27, z: prize.distance - 0.045, size: 0.17, lean: 0)
        case .letter:
            add(.letter, FlockInstance(x: 0.52, z: prize.distance, size: 1.05, tint: 0xc81f4e))
            add(number: prize.value, signed: false, x: 0.52, y: 0.29, z: prize.distance - 0.13, size: 0.12, lean: 0)
            guard let solid = next.solid else { return }
            // The tool inside turns slowly above its letter, so everybody sees what they write for.
            var tool = FlockInstance(x: 0.52, y: 0.86, z: prize.distance, size: 0.62, tint: next.tint)
            tool.pose.x = 0.9 + time * 1.4
            add(solid, tool)
        }
    }

    /// Throws a few drops into the air.
    ///
    /// Their paths follow from the splash alone, so nothing has to be remembered.
    private mutating func add(_ splash: FlockSplash) {
        let age = splash.age / FlockGame.splashTime
        let count = splash.radius > 0.3 ? 26 : 6
        for index in 0..<count where solids[FlockSolid.drop.rawValue].count < Self.mostDrops {
            let turn = Float(index) * 2.4 + splash.x * 30, wide = 0.5 + 0.5 * sin(Float(index) * 7.3)
            let away = splash.radius * (0.4 + 1.3 * wide) * age
            add(
                .drop,
                FlockInstance(
                    x: splash.x + cos(turn) * away, y: 0.06 + (0.4 + 0.5 * wide) * age * (1.05 - age) * 1.4,
                    z: splash.distance + sin(turn) * away,
                    size: splash.radius * 0.24 * (1 - age * 0.8) * (splash.isBlast ? 0.7 : 1),
                    tint: splash.isBlast ? FlockTool.cannon.tint : 0xe5263d))
        }
    }

    private mutating func addBar(x: Float, y: Float, z: Float, width: Float, tint: UInt32) {
        guard width > 0 else { return }
        var bar = FlockInstance(x: x, y: y, z: z, size: 0.05, tint: tint)
        // The width is a multiple of a digit with the same height.
        bar.pose = SIMD4(-1, Self.facing, width / (2 * 0.05 * 0.75), 0)
        numbers.append(bar)
    }

    /// The backward lean that turns a number to the camera.
    private static let facing: Float = 0.646

    private mutating func add(
        number: Int, signed: Bool, x: Float, y: Float, z: Float, size: Float, lean: Float = facing
    ) {
        var glyphs: [Float] = []
        var left = number.magnitude
        repeat {
            glyphs.append(Float(left % 10))
            left /= 10
        } while left > 0
        if signed || number < 0 { glyphs.append(number < 0 ? 11 : 10) }
        // Long numbers shrink to stay on their board.
        let fit = min(size, 0.78 / (1.12 * Float(glyphs.count)))
        for (index, glyph) in glyphs.enumerated() {
            let place = x + (Float(glyphs.count - 1) / 2 - Float(index)) * fit * 1.12
            var digit = FlockInstance(x: place, y: y, z: z, size: fit)
            digit.pose = SIMD4(glyph, lean, 1, 0)
            numbers.append(digit)
        }
    }

    /// Arranges the flock like the seeds of a sunflower, which stays even for every number of feathers.
    private mutating func add(flock game: FlockGame, at time: Float, isPlaying: Bool, jolt: Float) {
        let count = min(game.feathers, Self.mostFeathers)
        guard count > 0 else { return }
        let wide = max(game.width, 0.15), lean = (game.target - game.x) * 0.7
        for index in 1..<max(count, 1) {
            let turn = Float(index) * 2.399_963
            let reach = (Float(index) / Float(count)).squareRoot() * wide
            let hop = sin(time * 10 + Float(index) * 1.7)
            var feather = FlockInstance(
                x: game.x + cos(turn) * reach, y: max(hop, 0) * 0.018, z: 0.05 + sin(turn) * reach, size: 0.29)
            feather.pose = SIMD4(
                .pi + 0.3 * sin(Float(index) * 3.1), lean + 0.06 * hop, min(hop, 0) * 0.05 - jolt * 0.55, 0)
            add(.feather, feather)
            hold(game.tool, beside: feather, size: 0.32)
        }
        var vane = FlockInstance(x: game.x, z: 0.02 - wide * 0.95, size: 0.38)
        vane.pose = SIMD4(isPlaying ? .pi : 0, lean + 0.05 * sin(time * 5), -jolt * 0.55, 0)
        add(.vane, vane)
        hold(game.tool, beside: vane, size: 0.38)
        add(number: game.feathers, signed: false, x: game.x, y: 0.05, z: -0.17 - wide, size: 0.08)
    }

    /// Gives a feather its tool, which always points up the path.
    private mutating func hold(_ tool: FlockTool, beside feather: FlockInstance, size: Float) {
        guard let solid = tool.solid else { return }
        var held = FlockInstance(
            x: feather.place.x + size * 0.32, y: feather.place.y + size * 0.62, z: feather.place.z + size * 0.42,
            size: size, tint: tool.tint)
        held.pose.y = feather.pose.y
        add(solid, held)
    }
}
