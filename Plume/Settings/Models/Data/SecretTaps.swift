/// Counts the taps on a hidden place in Settings.
///
/// The first two look like nothing happened, in case they were an accident. The view starts over after ``pause``.
nonisolated struct SecretTaps: Equatable {
    /// The taps it takes.
    static let goal = 5
    /// How long a person may wait before the next tap.
    static let pause = Duration.seconds(2)

    /// The taps so far, from zero to ``goal``.
    private(set) var count = 0

    /// The taps that are left, once it is clear that they are meant.
    var left: Int? { (3..<Self.goal).contains(count) ? Self.goal - count : nil }

    /// Counts one tap.
    ///
    /// - Returns: True for the last one that was needed. The next tap starts a new round.
    mutating func tap() -> Bool {
        count = count >= Self.goal ? 1 : count + 1
        return count == Self.goal
    }

    /// Starts over.
    mutating func reset() { count = 0 }
}
