#if DEBUG
    import Foundation

    /// Plays the game by itself, so a measurement or a picture can be repeated without touching anything.
    ///
    /// Start a debug build with `-uitest-autoplay 60`, where the number is the seconds of play to skip.
    nonisolated struct FakePilot {
        /// The seconds to play before the first frame.
        let skipped: Float

        /// Reads the launch argument.
        ///
        /// - Returns: Nil unless Plume was opened with the argument and a number from 0 to 900.
        init?() {
            guard let text = UserDefaults.standard.string(forKey: "uitest-autoplay"), let seconds = Float(text),
                (0...900).contains(seconds)
            else { return nil }
            skipped = seconds
        }

        /// Chooses the lane that a careful person would choose.
        ///
        /// - Parameter game: The game to steer.
        static func steer(_ game: inout FlockGame) {
            guard let nearest = game.blots.min(by: { $0.distance < $1.distance }) else {
                game.move(to: 0.5)
                return
            }
            game.move(to: nearest.distance < 3 ? nearest.x : 0.5)
        }
    }
#endif
