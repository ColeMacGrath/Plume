import Foundation
import Testing
@testable import Plume

/// Covers what the feather game keeps on the device, and that it never trusts it.
@MainActor struct FlockStoreTests {
    /// A game in the middle, with ink and prizes on the path.
    private static let game: FlockGame = {
        var game = FlockGame(seed: 5)
        while game.time < 60 {
            FakePilot.steer(&game)
            game.step()
        }
        return game
    }()

    /// Runs a check with settings that nothing else uses.
    private func withDefaults(_ check: (UserDefaults) throws -> Void) throws {
        let suite = "PlumeGame-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try check(defaults)
    }

    /// Changes a saved game like someone who edits the file.
    private func edited(_ change: (inout [String: Any]) throws -> Void) throws -> FlockGame? {
        let data = try PropertyListEncoder().encode(Self.game)
        var values = try #require(
            try unsafe PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        try change(&values)
        return FlockStore.game(
            from: try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0))
    }

    @Test func `A saved game continues where it stopped`() throws {
        try withDefaults { defaults in
            let store = FlockStore(defaults: defaults)
            #expect(store.load() == nil && store.best == 0)
            store.save(Self.game)
            var game = try #require(store.load())
            #expect(game.blots == Self.game.blots && game.feathers == Self.game.feathers)
            let time = game.time
            for _ in 0..<600 where !game.isOver { game.step() }
            #expect(game.time > time)
            store.remove()
            #expect(store.load() == nil)
            defaults.set(-7, forKey: "featherGameBest")
            #expect(store.best == 0)
        }
    }

    @Test(arguments: [Data(), Data(repeating: 7, count: 500), Data(count: 500_000)])
    func `Damaged bytes are refused`(data: Data) { #expect(FlockStore.game(from: data) == nil) }

    @Test func `Another kind of value is refused`() throws {
        try withDefaults { defaults in
            for value in ["text", 5, ["list"], true] as [Any] {
                defaults.set(value, forKey: "featherGame")
                #expect(FlockStore(defaults: defaults).load() == nil)
            }
        }
    }

    @Test(
        arguments: [
            ("feathers", 0), ("feathers", -5), ("feathers", 1_000_000), ("time", .nan), ("time", -1), ("x", 9),
            ("target", .infinity), ("untilShot", -1e9), ("ink", 1e9), ("score", -1), ("tool", 9), ("letters", -1),
            ("collected", -1), ("travel", .nan),
        ] as [(String, Double)])
    func `A value outside the rules is refused`(key: String, value: Double) throws {
        let unchanged = try edited { _ in }
        #expect(unchanged != nil)
        let isWhole = ["feathers", "score", "tool", "letters", "collected"].contains(key)
        let wrong: Any = isWhole ? Int(value) : value
        let game = try edited { values in values[key] = wrong }
        #expect(game == nil)
    }

    @Test(
        arguments: [
            ("health", 0), ("health", 2_000_000_000), ("strength", 2_000_000_000), ("push", 1e9), ("swing", -4),
            ("distance", .nan), ("x", 50), ("wet", -1),
        ] as [(String, Double)])
    func `Impossible ink is refused`(key: String, value: Double) throws {
        let game = try edited { values in
            var blots = try #require(values["blots"] as? [[String: Any]])
            try #require(!blots.isEmpty)
            blots[0][key] = ["health", "strength"].contains(key) ? Int(value) as Any : value
            values["blots"] = blots
        }
        #expect(game == nil)
    }

    @Test func `Too much of anything is refused`() throws {
        for (key, count) in [("blots", 5000), ("prizes", 40)] {
            let game = try edited { values in
                let list = try #require(values[key] as? [Any])
                values[key] = Array(repeating: try #require(list.first), count: count)
            }
            #expect(game == nil, "\(key)")
        }
    }

    @Test func `A gate can take the last feathers`() throws {
        let poor = try edited { values in
            values["feathers"] = 2
            values["x"] = 0.5
            values["target"] = 0.5
            var gate = try #require(
                (values["prizes"] as? [[String: Any]])?.first { ($0["value"] as? Int).map { abs($0) < 9_999 } == true })
            gate["distance"] = 0.25
            gate["value"] = -50
            values["prizes"] = [gate]
        }
        var game = try #require(poor)
        for _ in 0..<60 { game.step() }
        #expect(game.isOver && game.feathers == 0)
    }

    // MARK: What the running game keeps

    @Test func `A stopped game waits for the next time`() throws {
        try withDefaults { defaults in
            let store = FlockStore(defaults: defaults), model = GameModel()
            model.restore(from: store)
            #expect(model.phase == .ready)
            model.pause()
            #expect(store.load() == nil)
            model.start()
            model.advance(to: 0)
            for frame in 1...300 { model.advance(to: Double(frame) / 60) }
            model.pause()
            #expect(model.phase == .paused)
            let next = GameModel()
            next.restore(from: store)
            #expect(next.phase == .paused && next.game.time == model.game.time)
            // Asking again must not throw the running game away.
            next.resume()
            next.restore(from: store)
            #expect(next.phase == .playing)
            next.start()
            #expect(store.load() == nil)
        }
    }

    @Test func `A lost game leaves only the best score`() throws {
        try withDefaults { defaults in
            let store = FlockStore(defaults: defaults), model = GameModel()
            model.restore(from: store)
            model.start()
            var now = 0.0
            model.advance(to: now)
            while model.phase == .playing || model.phase == .ending, now < 300 {
                now += 1 / 60
                model.advance(to: now)
            }
            #expect(model.phase == .over)
            #expect(store.load() == nil && store.best == model.score && model.score > 0)
        }
    }

    @Test func `A game from private browsing leaves nothing`() {
        let keys = ["featherGame", "featherGameBest"]
        func values() -> [String] { keys.map { String(describing: UserDefaults.standard.object(forKey: $0)) } }
        let before = values(), model = GameModel()
        model.restore(from: nil)
        #expect(model.phase == .ready && model.best == 0)
        model.start()
        model.advance(to: 0)
        for frame in 1...300 { model.advance(to: Double(frame) / 60) }
        model.pause()
        #expect(model.phase == .paused)
        #expect(values() == before)
    }

    @Test func `A long hiccup doesn’t skip the game ahead`() {
        let model = GameModel()
        model.start()
        model.advance(to: 0)
        model.advance(to: 3600)
        #expect(model.game.time < 0.2)
        model.advance(to: 5)
        #expect(model.game.time < 0.2)
    }
}
