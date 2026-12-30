import Foundation

/// Keeps one waiting game and the best score in the app's own settings.
///
/// It holds only numbers of the game, never anything about pages, and nothing leaves the device.
nonisolated struct FlockStore {
    /// Where both values are kept.
    let defaults: UserDefaults

    private static let gameKey = "featherGame"
    private static let bestKey = "featherGameBest"
    /// More than the largest game needs.
    ///
    /// Anything bigger is damaged and isn't read.
    private static let limit = 400_000

    /// The best score so far, or zero.
    var best: Int {
        get { max(defaults.integer(forKey: Self.bestKey), 0) }
        nonmutating set { defaults.set(newValue, forKey: Self.bestKey) }
    }

    /// Reads the waiting game.
    ///
    /// - Returns: The game, or nil if there is none or its values can't come from the rules.
    func load() -> FlockGame? {
        guard let data = defaults.data(forKey: Self.gameKey) else { return nil }
        return Self.game(from: data)
    }

    /// Saves a game in place of the last one.
    ///
    /// - Parameter game: The game to keep. If it can't be encoded, the last one stays.
    func save(_ game: FlockGame) {
        guard let data = try? PropertyListEncoder().encode(game) else { return }
        defaults.set(data, forKey: Self.gameKey)
    }

    /// Forgets the waiting game.
    func remove() { defaults.removeObject(forKey: Self.gameKey) }

    /// Decodes a saved game without trusting it.
    ///
    /// - Parameter data: The saved bytes.
    /// - Returns: The game, or nil if the bytes are too long, malformed or outside the rules.
    static func game(from data: Data) -> FlockGame? {
        guard data.count <= limit, let game = try? PropertyListDecoder().decode(FlockGame.self, from: data),
            game.isSound
        else { return nil }
        return game
    }
}
