import Foundation
import Observation

/// Runs one game and tells the interface what changed.
///
/// The game itself changes sixty times a second and isn't observed. Views only follow the few values below, which
/// change a few times a second at most.
@Observable
final class GameModel {
    /// Where the person is in the game.
    enum Phase {
        /// Nothing has started yet.
        case ready
        /// The game is running.
        case playing
        /// The last feather was just lost, and the last scene still plays.
        case ending
        /// The game waits, for example because the window is in the background.
        case paused
        /// The last feather is gone.
        case over
    }

    /// Where the person is in the game.
    private(set) var phase = Phase.ready
    /// The feathers in the flock.
    private(set) var feathers = 0
    /// The hits given to ink in this game.
    private(set) var score = 0
    /// What the flock writes with.
    private(set) var tool = FlockTool.quill
    /// The best score so far on this device.
    private(set) var best = 0
    /// How many times a large blot landed on the flock.
    private(set) var kicks = 0
    /// Whether to leave out the last scene, for Reduce Motion.
    @ObservationIgnored var isCalm = false
    /// How many gates and letters the flock has collected.
    private(set) var collected = 0

    /// The game that is drawn.
    @ObservationIgnored private(set) var game: FlockGame
    /// The direction of the key that is held down, from -1 to 1, or 0 for none.
    @ObservationIgnored var push: Float = 0

    @ObservationIgnored private var last: Double?
    @ObservationIgnored private var owed: Double = 0
    @ObservationIgnored private var store: FlockStore?
    @ObservationIgnored private var isRestored = false
    #if DEBUG
        @ObservationIgnored private let pilot = FakePilot()
        private var isPiloted: Bool { pilot != nil }
    #else
        private let isPiloted = false
    #endif

    /// Creates a game that keeps nothing until ``restore(from:)`` gives it a place for that.
    init() {
        game = Self.sample
        report()
    }

    /// Brings the last game back, which waits until the person continues it.
    ///
    /// Only the first call does something, so a view can ask whenever it appears.
    ///
    /// - Parameter store: Where the game and the best score are kept, or nil to keep nothing.
    func restore(from store: FlockStore?) {
        guard !isRestored else { return }
        isRestored = true
        self.store = store
        best = store?.best ?? 0
        if let saved = store?.load() {
            game = saved
            phase = .paused
        }
        #if DEBUG
            if let pilot {
                game = FlockGame(seed: 7)
                while game.time < pilot.skipped, !game.isOver {
                    FakePilot.steer(&game)
                    game.step()
                }
                phase = .playing
            }
        #endif
        report()
    }

    /// A sheet with a few things on it, behind the first screen.
    private static var sample: FlockGame {
        var game = FlockGame(seed: 3)
        for _ in 0..<420 { game.step() }
        return game
    }

    /// Whether the sheet needs new frames.
    var isMoving: Bool { phase == .playing || phase == .ending }

    /// Whether the person can steer.
    var isPlaying: Bool { phase == .playing }

    /// Starts over with a new sheet.
    func start() {
        game = FlockGame(seed: .random(in: .min ... .max))
        store?.remove()
        run()
    }

    /// Continues a waiting game.
    func resume() {
        guard phase == .paused else { return }
        run()
    }

    /// Stops the game where it is and saves it.
    ///
    /// Does nothing unless it is running.
    func pause() {
        // Nobody needs to see the end of a lost game later.
        if phase == .ending { phase = .over }
        guard phase == .playing, !isPiloted else { return }
        phase = .paused
        push = 0
        store?.save(game)
    }

    /// Does what the main button of the current screen does, or pauses a running game.
    func toggle() {
        switch phase {
        case .ready, .over: start()
        case .paused: resume()
        case .playing: pause()
        case .ending: break
        }
    }

    /// Sends the flock to a place across the sheet, while the game is running.
    ///
    /// - Parameter place: The place, where -1 and 1 are the edges of the sheet.
    func move(to place: Float) {
        guard phase == .playing else { return }
        game.move(to: place)
    }

    /// Moves the game to a moment in time.
    ///
    /// The rules always advance in equal steps, so the game is equally fast at every frame rate.
    ///
    /// - Parameter now: The time of the frame in seconds.
    func advance(to now: Double) {
        guard isMoving else { return }
        // After a hiccup the game continues instead of catching up, which nobody could react to.
        owed += min(max(now - (last ?? now), 0), 0.1)
        last = now
        let tick = Double(FlockGame.tick)
        while owed >= tick, !game.isSettled {
            owed -= tick
            if push != 0 { game.move(to: game.target + push * 2.6 * FlockGame.tick) }
            #if DEBUG
                if isPiloted, !game.isOver { FakePilot.steer(&game) }
            #endif
            game.step()
        }
        report()
        if game.isOver, phase == .playing { finish() }
        if game.isSettled { phase = .over }
    }

    private func run() {
        push = 0
        last = nil
        owed = 0
        phase = .playing
        report()
    }

    private func finish() {
        phase = isCalm ? .over : .ending
        push = 0
        store?.remove()
        guard score > best, !isPiloted else { return }
        best = score
        store?.best = score
    }

    /// Hands changed numbers to the views.
    ///
    /// Setting an equal value would still redraw them.
    private func report() {
        if feathers != game.feathers { feathers = game.feathers }
        if score != game.score { score = game.score }
        if tool != game.tool { tool = game.tool }
        if kicks != game.kicks { kicks = game.kicks }
        if collected != game.collected { collected = game.collected }
    }
}
