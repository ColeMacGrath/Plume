/// The rules of the feather game, without any drawing, clock or input of its own.
///
/// A flock of feathers writes by itself. The person only moves it sideways and decides what it writes at: the ink that
/// comes down the left lane, or the prizes in the right one. It never ends by itself and gets harder until it is lost.
/// The same seed, steps and targets always give the same game.
nonisolated struct FlockGame: Codable, Equatable {
    /// The seconds that one call of ``step()`` moves the game ahead.
    static let tick: Float = 1 / 60
    /// The distance at which blots and prizes appear.
    static let horizon: Float = 12
    /// The most blots on the sheet at once.
    ///
    /// Later waves bring stronger blots instead of more of them.
    static let crowd = 600
    /// The most feathers a flock can have.
    static let largest = 9_999
    /// How far the middle of the flock can move from the middle of the sheet.
    static let reach: Float = 0.8
    /// The seconds that a splash stays.
    static let splashTime: Float = 0.35
    /// The seconds from the last lost feather until everything rests.
    static let endTime: Float = 2.3

    /// The feathers that are left.
    ///
    /// The game is over at zero.
    private(set) var feathers = 6
    /// The hits given to ink so far.
    private(set) var score = 0
    /// The seconds played.
    private(set) var time: Float = 0
    /// How far the sheet has moved, within one repetition of its lines.
    private(set) var travel: Float = 0
    /// The place of the flock across the sheet, from -1 to 1.
    private(set) var x: Float = -0.5
    /// Where the flock is going.
    ///
    /// It follows quickly but not at once.
    private(set) var target: Float = -0.5
    /// What the flock writes with.
    private(set) var tool = FlockTool.quill
    /// The letters opened so far.
    ///
    /// Each of the first four makes every feather hit harder.
    private(set) var letters = 0
    /// The seconds of faster writing that are left.
    private(set) var haste: Float = 0
    /// The ink on the sheet.
    private(set) var blots: [FlockBlot] = []
    /// The gates and letters on the sheet, nearest first.
    private(set) var prizes: [FlockPrize] = []
    /// The drops on their way.
    private(set) var shots: [FlockShot] = []
    /// The marks of blots that are gone.
    private(set) var splashes: [FlockSplash] = []
    /// The feathers that were just knocked out.
    private(set) var falls: [FlockFall] = []
    /// How many prizes the flock has collected.
    private(set) var collected = 0
    /// How many times a large blot landed on the flock.
    private(set) var kicks = 0
    /// How hard the flock is still shaken by a large blot, from 0 to 1.
    private(set) var jolt: Float = 0
    /// The seconds since the last feather was lost.
    private(set) var ending: Float = 0

    private var random: FlockRandom
    private var untilShot: Float = 0
    private var untilPrize: Float = 1
    private var untilBoss: Float = 30
    private var ink: Float = 0
    private var offered = 0

    /// Shots, splashes and everything else that only decorates a moment are left out.
    ///
    /// They last less than a second and would be most of the saved game.
    private enum CodingKeys: String, CodingKey {
        case feathers, score, time, travel, x, target, tool, haste, blots, prizes, collected, random, untilShot,
            untilPrize
        case untilBoss, ink, offered, letters
    }

    /// Starts a new game.
    ///
    /// - Parameter seed: Decides where everything appears.
    init(seed: UInt64) { random = FlockRandom(seed: seed) }

    /// Whether the values of a saved game are ones that the rules can produce.
    ///
    /// A saved file can be damaged or edited. Values outside these limits could stop the app or never end a wave.
    var isSound: Bool {
        let places = [travel, x, target, haste, untilShot, untilPrize, untilBoss, ink]
        return (1...Self.largest).contains(feathers) && (0...1_000_000_000).contains(score)
            && (0...1_000_000).contains(collected) && (0...1_000_000).contains(offered)
            && (0...1_000_000).contains(letters) && (0...86_400).contains(time)
            && places.allSatisfy { $0.isFinite && abs($0) <= 60 }
            && abs(x) <= 1 && abs(target) <= 1 && blots.count <= Self.crowd + 1 && prizes.count <= 16
            && blots.allSatisfy {
                abs($0.x) <= 1 && (-1...13).contains($0.distance) && (1...1_000_000_000).contains($0.strength)
                    && (1...$0.strength).contains($0.health) && (0...1).contains($0.hurt)
                    && (0...3).contains($0.wet) && (0...6).contains($0.push)
                    && (0...FlockBlot.swingTime).contains($0.swing)
            }
            && prizes.allSatisfy {
                (-1...13).contains($0.distance) && abs($0.value) <= Self.largest
                    && (0...1_000_000).contains($0.progress)
            }
    }

    /// Whether the last feather is gone.
    var isOver: Bool { feathers <= 0 }

    /// Whether the last scene after a lost game is finished too.
    var isSettled: Bool { isOver && ending >= Self.endTime }

    /// Half of the width of the flock, which grows slowly with its size.
    var width: Float { Self.width(of: feathers) }

    /// The speed of everything that comes closer, in distance per second.
    var pace: Float { 1.05 + min(time / 240, 0.75) }

    /// Returns half of the width of a flock.
    ///
    /// - Parameter feathers: The size of the flock.
    /// - Returns: The width in the units of ``x``, never more than a third of a lane.
    static func width(of feathers: Int) -> Float { min(0.05 + Float(max(feathers, 0)).squareRoot() * 0.02, 0.3) }

    /// Sends the flock somewhere.
    ///
    /// - Parameter place: A place across the sheet. Anything beyond ``reach`` stops there, and a value that isn't a
    ///   number is ignored.
    mutating func move(to place: Float) {
        guard place.isFinite else { return }
        target = min(max(place, -Self.reach), Self.reach)
    }

    /// Moves everything ahead by one ``tick``.
    ///
    /// Once the last feather is lost it only plays the last scene, and then does nothing.
    mutating func step() {
        guard !isOver else { return end() }
        time += Self.tick
        haste = max(haste - Self.tick, 0)
        x += (target - x) * 0.28
        pour()
        offer()
        advance()
        write()
        strike()
        arrive()
    }

    // MARK: What appears

    /// Adds the ink of this moment to the left lane.
    private mutating func pour() {
        untilBoss -= Self.tick
        if untilBoss <= 0 {
            untilBoss = 30
            let health = Self.hits(Self.demand(at: time) * 6 * power)
            blots.append(
                FlockBlot(x: -0.5, distance: Self.horizon, health: health, strength: health, isBoss: true))
        }
        // Beyond forty blots a second they get stronger instead of more.
        let demand = Self.demand(at: time)
        let strength = max(1, Self.hits((demand / 40).rounded(.up)))
        ink += demand / Float(strength) * Self.tick
        while ink >= 1 {
            ink -= 1
            guard blots.count < Self.crowd else { continue }
            blots.append(
                FlockBlot(
                    x: Float.random(in: -0.9 ... -0.1, using: &random),
                    distance: Self.horizon + Float.random(in: 0...0.5, using: &random), health: strength,
                    strength: strength, isBoss: false))
        }
    }

    /// How much more ink there is than at the start.
    ///
    /// It keeps growing, but more slowly than a flock can.
    private static func growth(at time: Float) -> Float {
        let step = 1 + time / 18
        let late = time / 130
        return step * step * (1 + late * late * late)
    }

    /// The hits per second that it takes to stop all the ink.
    private static func demand(at time: Float) -> Float { 2.2 * growth(at: time) }

    /// Adds the next gate or letter to the right lane.
    private mutating func offer() {
        untilPrize -= Self.tick
        guard untilPrize <= 0 else { return }
        untilPrize = 3.6
        let size = Self.growth(at: time)
        offered += 1
        // The third prize is a letter and then every sixth, so each tool has its turn of about twenty seconds.
        if offered % 6 == 3 {
            prizes.append(
                FlockPrize(kind: .letter, distance: Self.horizon, value: Self.limited(14 * size)))
        } else {
            let start = Float.random(in: -4...2, using: &random) * size.squareRoot()
            prizes.append(FlockPrize(kind: .gate, distance: Self.horizon, value: Self.limited(start)))
        }
    }

    /// How much harder every feather hits than at the start.
    private var power: Float { 1 + 0.6 * Float(min(letters, 4)) }

    /// Converts hits without ever overflowing, however long a game lasts.
    private static func hits(_ value: Float) -> Int { Int(min(max(value, 0), 1_000_000)) }

    private static func limited(_ value: Float) -> Int { Int(min(max(value, -9_999), 9_999)) }

    // MARK: What moves

    private mutating func advance() {
        let step = pace * Self.tick
        travel = (travel + step).truncatingRemainder(dividingBy: 4)
        for index in blots.indices {
            walk(&blots[index], by: step)
        }
        for index in prizes.indices { prizes[index].distance -= step }
        for index in shots.indices {
            if shots[index].tool == .cannon {
                let part = min(Self.tick / max(shots[index].flight, Self.tick), 1)
                shots[index].x += shots[index].way.x * part
                shots[index].distance += shots[index].way.y * part
                shots[index].way *= 1 - part
                shots[index].flight -= Self.tick
            } else {
                shots[index].distance += Self.shotSpeed * Self.tick
            }
        }
        shots.removeAll { $0.distance > Self.horizon }
        fade()
    }

    /// Lets everything that only decorates a moment go on.
    private mutating func fade() {
        for index in splashes.indices { splashes[index].age += Self.tick }
        splashes.removeAll { $0.age >= Self.splashTime }
        for index in falls.indices { falls[index].age += Self.tick }
        falls.removeAll { $0.age >= FlockFall.time }
        jolt = max(jolt - Self.tick * 3, 0)
    }

    /// Moves one blot closer, or lets the large one jump once it stands in front of the flock.
    private func walk(_ blot: inout FlockBlot, by step: Float) {
        blot.hurt = max(blot.hurt - Self.tick * 6, 0)
        blot.wet = max(blot.wet - Self.tick, 0)
        if blot.push > 0 {
            blot.distance = min(blot.distance + blot.push * Self.tick, Self.horizon)
            blot.push = max(blot.push - Self.tick * Self.drag, 0)
            return
        }
        let slow: Float = blot.wet > 0 ? 0.45 : 1
        guard blot.isBoss else {
            blot.distance -= step * slow
            return
        }
        if blot.distance > FlockBlot.stand {
            blot.swing = 0
            blot.distance = max(blot.distance - step * 0.8 * slow, FlockBlot.stand)
        } else {
            blot.swing += Self.tick * slow
            if blot.swing > FlockBlot.swingTime { blot.swing = Self.tick }
        }
    }

    /// Plays the last scene: the ink gathers where the flock was.
    private mutating func end() {
        guard !isSettled else { return }
        ending += Self.tick
        time += Self.tick
        shots.removeAll()
        for index in blots.indices {
            let blot = blots[index]
            blots[index].hurt = 0
            blots[index].swing = 0
            let rest = (blot.isBoss ? FlockBlot.stand : 0.45) + abs(blot.x) * 0.5
            blots[index].distance = max(blot.distance - pace * Self.tick, min(blot.distance, rest))
        }
        fade()
    }

    private static let shotSpeed: Float = 15
    /// How quickly a thrown blot slows down.
    private static let drag: Float = 9

    /// Lets the flock write one row of drops when it is time.
    ///
    /// A large flock doesn't write more drops, each one is worth more. So a frame costs the same with six feathers and
    /// with six thousand.
    private mutating func write() {
        untilShot -= Self.tick
        guard untilShot <= 0 else { return }
        untilShot += haste > 0 ? tool.pause / 2 : tool.pause
        let columns = min(feathers, tool.columns)
        // Every feather gives a little more than one hit a second with a quill.
        let volley = max(columns, Int((Float(feathers) * tool.pause * tool.force * power).rounded(.up)))
        for column in 0..<columns {
            let offset = columns == 1 ? 0 : Float(column) / Float(columns - 1) * 2 - 1
            let power = volley / columns + (column < volley % columns ? 1 : 0)
            var shot = FlockShot(x: x + offset * width * tool.spread, distance: 0.2, power: power)
            shot.tool = tool
            if tool == .cannon { aim(&shot) }
            shots.append(shot)
        }
    }

    /// Points a ball at the place where the nearest thing in the flock's lane will be when it lands.
    private func aim(_ shot: inout FlockShot) {
        var goal = SIMD2(shot.x, 6)
        if x > 0 {
            if let prize = prizes.first(where: { $0.distance > 0 }) {
                goal = SIMD2(0.5, prize.distance - pace * FlockTool.flight)
            }
        } else if let blot = blots.min(by: { $0.distance < $1.distance }) {
            // The large blot comes first, as long as nothing else is about to arrive.
            let boss = blot.distance > 2 ? blots.first { $0.isBoss && $0.distance < 9 } : nil
            let next = boss ?? blot
            // A thrown blot first flies back and only then walks on.
            let back = next.push / Self.drag
            let walk = max(FlockTool.flight - back, 0) * pace * (next.wet > 0 ? 0.45 : 1)
            // A crowd is thickest a little behind its first blot, and this blast covers the whole lane from its middle.
            goal = SIMD2(-0.5, next.distance + next.push * back / 2 - walk + (next.isBoss ? 0 : FlockTool.blast * 0.6))
        }
        goal.y = min(max(goal.y, 0.4), Self.horizon - 0.5)
        shot.way = goal - SIMD2(shot.x, shot.distance)
        shot.flight = FlockTool.flight
    }

    // MARK: What meets

    private mutating func strike() {
        for index in shots.indices {
            switch shots[index].tool {
            case .cannon:
                guard shots[index].flight <= 0 else { continue }
                land(index)
            case .quill, .pen, .brush:
                if shots[index].x > 0 { hitPrize(index) } else { hitBlots(index) }
            }
        }
        shots.removeAll { $0.power <= 0 }
        blots.removeAll { $0.health <= 0 }
        prizes.removeAll { $0.kind == .letter && $0.value <= 0 }
    }

    /// The hits that add one feather to a gate.
    ///
    /// It rises with the flock, so a large flock can't outgrow the ink forever.
    private var price: Int { 5 + Self.hits(Self.growth(at: time) * 0.3) + feathers / 4 }

    private mutating func hitPrize(_ shot: Int) {
        // The nearest prize stops every drop, so a letter protects the gate behind it.
        // One row can hold several drops, and only the first of them may open a letter.
        guard let index = prizes.firstIndex(where: { $0.distance > 0 && ($0.kind == .gate || $0.value > 0) }),
            shots[shot].tool == .cannon || prizes[index].distance <= shots[shot].distance
        else { return }
        let power = shots[shot].power
        shots[shot].power = 0
        switch prizes[index].kind {
        case .letter:
            prizes[index].value -= power
            guard prizes[index].value <= 0 else { return }
            haste = 5
            tool = tool.next
            letters += 1
            collected += 1
            splash(x: 0.5, distance: prizes[index].distance, radius: 0.4)
        case .gate:
            let price = price
            prizes[index].progress += power
            let gained = prizes[index].progress / price
            prizes[index].progress %= price
            prizes[index].value = min(prizes[index].value + gained, Self.largest)
        }
    }

    private mutating func hitBlots(_ shot: Int) {
        let place = shots[shot].x, tip = shots[shot].distance, tool = shots[shot].tool
        // A lance meets every blot exactly once, in the step in which its tip passes.
        let passed = (Self.shotSpeed + pace) * Self.tick
        for index in blots.indices where blots[index].health > 0 {
            let blot = blots[index]
            // Wider than the blot looks, because a near miss feels like a mistake of the game.
            guard abs(blot.x - place) < blot.radius + 0.05,
                tool == .pen
                    ? blot.distance <= tip && blot.distance > tip - passed
                    : abs(blot.distance - tip) < 0.2 + blot.radius
            else { continue }
            let hits = min(blot.health, shots[shot].power)
            blots[index].health -= hits
            blots[index].hurt = 1
            if tool == .brush { paint(around: blot) }
            if tool != .pen { shots[shot].power -= hits }
            score += hits
            if blots[index].health <= 0 { splash(x: blot.x, distance: blot.distance, radius: blot.radius * 1.8) }
            if shots[shot].power <= 0 { return }
        }
    }

    /// Paints a blot and everything close to it.
    private mutating func paint(around center: FlockBlot) {
        for index in blots.indices {
            let x = blots[index].x - center.x, distance = blots[index].distance - center.distance
            if x * x + distance * distance < 0.25 { blots[index].wet = 2.5 }
        }
    }

    /// Lets a ball burst where it landed, which throws every blot around it back.
    private mutating func land(_ shot: Int) {
        let ball = shots[shot]
        splashes.append(FlockSplash(x: ball.x, distance: ball.distance, radius: FlockTool.blast, isBlast: true))
        guard ball.x <= 0 else {
            hitPrize(shot)
            shots[shot].power = 0
            return
        }
        shots[shot].power = 0
        for index in blots.indices where blots[index].health > 0 {
            let blot = blots[index]
            let x = blot.x - ball.x, distance = blot.distance - ball.distance
            let reach = FlockTool.blast + blot.radius
            let square = x * x + distance * distance
            // The large blot is too heavy to be thrown. The others fly even when the blast itself doesn't reach them.
            if !blot.isBoss, square < 1.2 { blots[index].push = 3.6 }
            guard square < reach * reach else { continue }
            let hits = min(blot.health, ball.power)
            blots[index].health -= hits
            blots[index].hurt = 1
            score += hits
            if blots[index].health <= 0 { splash(x: blot.x, distance: blot.distance, radius: blot.radius * 1.8) }
        }
    }

    private mutating func splash(x: Float, distance: Float, radius: Float) {
        guard splashes.count < 120 else { return }
        splashes.append(FlockSplash(x: x, distance: distance, radius: radius))
    }

    /// Settles everything that reached the flock's line.
    private mutating func arrive() {
        var lost = 0
        for index in blots.indices {
            let blot = blots[index]
            if blot.distance <= 0 {
                lost += blot.health
                splash(x: blot.x, distance: 0, radius: blot.radius * 1.8)
            } else if blot.swing >= FlockBlot.landing, blot.swing - Self.tick < FlockBlot.landing {
                // A landing never costs more than a third of the flock, so the large blot can be beaten in between.
                lost += min(blot.health, feathers / 3 + 2)
                kicks += 1
                jolt = 1
                splash(x: x, distance: 0.1, radius: 0.5)
            }
        }
        blots.removeAll { $0.distance <= 0 }
        for prize in prizes where prize.distance <= 0 && x + width * 0.5 > 0 {
            switch prize.kind {
            case .gate:
                feathers = min(feathers + prize.value, Self.largest)
                collected += 1
            case .letter:
                // Walking into a sealed letter costs a tenth of the flock.
                lost += max(1, feathers / 10)
            }
        }
        prizes.removeAll { $0.distance <= 0 }
        // A gate can take more feathers than there are.
        lost = min(lost, max(feathers, 0))
        feathers = max(feathers - lost, 0)
        for index in 0..<(isOver ? 14 : min(lost, 6)) where falls.count < 40 {
            falls.append(FlockFall(x: x, turn: time * 7 + Float(index) * 2.4))
        }
    }
}
