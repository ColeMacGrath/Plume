import CoreGraphics
import Testing
import simd
@testable import Plume

/// Covers the rules, the layout and the limits of the feather game without drawing it.
struct FlockGameTests {
    /// Plays like a careful person.
    private func play(_ game: inout FlockGame, for seconds: Float) {
        let end = game.time + seconds
        while game.time < end, !game.isOver {
            FakePilot.steer(&game)
            game.step()
        }
    }

    @Test func `The same seed gives the same game`() {
        var first = FlockGame(seed: 5), second = FlockGame(seed: 5), other = FlockGame(seed: 6)
        play(&first, for: 90)
        play(&second, for: 90)
        play(&other, for: 90)
        #expect(first == second)
        #expect(first != other)
    }

    @Test func `Only real places steer the flock`() {
        var game = FlockGame(seed: 1)
        game.move(to: .nan)
        #expect(game.target == -0.5)
        game.move(to: .infinity)
        #expect(game.target == -0.5)
        game.move(to: 50)
        #expect(game.target == FlockGame.reach)
    }

    @Test func `Ignoring the ink loses the game, which then rests`() {
        var game = FlockGame(seed: 2)
        game.move(to: 0.8)
        while !game.isOver, game.time < 600 { game.step() }
        #expect(game.isOver && game.feathers == 0)
        for _ in 0..<200 { game.step() }
        #expect(game.isSettled)
        let end = game
        game.step()
        #expect(game == end)
    }

    @Test(arguments: 0..<6 as Range<UInt64>)
    func `A long game stays inside its limits`(seed: UInt64) {
        var game = FlockGame(seed: seed), frame = FlockFrame(), tools: [FlockTool] = []
        var most = 0, bytes = 0, scattered = 0, count = 0, isSound = true
        while !game.isSettled, game.time < 400 {
            if !game.isOver { FakePilot.steer(&game) }
            let tool = game.tool, kicks = game.kicks, feathers = game.feathers
            game.step()
            count += 1
            if game.tool != tool {
                #expect(game.tool == tool.next)
                tools.append(game.tool)
            }
            if game.kicks > kicks { #expect(game.feathers < feathers) }
            most = max(most, game.blots.count)
            scattered = max(scattered, game.falls.count)
            guard count.isMultiple(of: 30) else { continue }
            if !game.isOver { isSound = isSound && game.isSound }
            frame.draw(game, isPlaying: true, isCalm: false)
            let parts = frame.solids.map(\.count) + [frame.numbers.count, frame.shots.count]
            // Every part starts at a step of 256 bytes.
            bytes = max(bytes, parts.reduce(0) { $0 + ($1 * MemoryLayout<FlockInstance>.stride + 255) & ~255 })
        }
        #expect(isSound)
        #expect(most <= FlockGame.crowd + 1)
        #expect(scattered <= 40)
        // The renderer leaves out what doesn’t fit, so a full path has to fit.
        #expect(bytes > 0 && bytes < 96 * 1024)
        #expect(Set(tools) == [.pen, .brush, .cannon])
    }

    @Test(arguments: 0..<40 as Range<UInt64>)
    func `Sudden moves never stop a game`(seed: UInt64) {
        var game = FlockGame(seed: seed &* 977), random = FlockRandom(seed: seed)
        while !game.isSettled, game.time < 200 {
            if Int.random(in: 0..<30, using: &random) == 0 {
                game.move(to: Float.random(in: -1...1, using: &random))
            }
            game.step()
        }
        #expect(game.isOver || game.isSound)
    }

    @Test(
        arguments: [
            (420, 912, 68, 0, 34), (912, 420, 0, 68, 21), (466, 678, 0, 84, 20), (1024, 1366, 32, 0, 20),
            (1366, 1024, 32, 0, 20), (360, 460, 28, 0, 0), (2560, 1300, 28, 0, 0),
        ] as [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)])
    func `The path fits every window`(
        width: CGFloat, height: CGFloat, top: CGFloat, right: CGFloat, bottom: CGFloat
    ) {
        let field = FlockField(
            size: CGSize(width: width, height: height),
            safe: CGRect(x: 0, y: top, width: width - right, height: height - top - bottom))
        func point(_ x: Float, _ z: Float) -> CGPoint {
            let place = field.camera.matrix * SIMD4(x, 0, z, 1)
            return CGPoint(
                x: CGFloat(place.x / place.w + 1) / 2 * width, y: CGFloat(1 - place.y / place.w) / 2 * height)
        }
        let left = point(-1, 0), edge = point(1, 0)
        #expect(left.x >= 0 && edge.x <= width && point(0, -0.55).y < height - bottom)
        // The flock is exactly under the finger.
        #expect(abs(field.place(at: edge.x) - 1) < 0.002 && abs(field.place(at: left.x) + 1) < 0.002)
        let pixels = field.pixels(scale: 3)
        #expect(pixels.width * pixels.height <= FlockField.mostPixels * 1.01)
    }

    @Test(arguments: [0, 36, 52] as [CGFloat])
    func `Window controls move the score below them without moving the lanes`(overlap: CGFloat) {
        let size = CGSize(width: 900, height: 640)
        let safe = CGRect(x: 0, y: 12, width: 900, height: 608)
        let full = FlockField(size: size, safe: safe)
        let window = FlockField(size: size, safe: safe, topOverlap: overlap)
        #expect(window.panel.minY == safe.minY + overlap)
        #expect(window.panel.maxY == safe.maxY)
        #expect(window.camera == full.camera)
        #expect(window.place(at: 350) == full.place(at: 350))
    }

    @Test func `A fold separates the path from the words`() {
        let upright = FlockField(
            size: CGSize(width: 678, height: 466), safe: CGRect(x: 0, y: 0, width: 678, height: 446),
            fold: CGRect(x: 329, y: 0, width: 20, height: 446))
        #expect(upright.center - upright.half >= 349 && upright.card.maxX <= 329)
        let level = FlockField(
            size: CGSize(width: 466, height: 678), safe: CGRect(x: 0, y: 0, width: 466, height: 658),
            fold: CGRect(x: 0, y: 329, width: 466, height: 20))
        #expect(level.card.maxY <= 329)
        #expect(FlockField(size: .zero, safe: .zero).camera.half.isFinite)
    }
}
