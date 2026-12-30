/// A small random number generator whose place can be saved, so a resumed game continues the same way.
///
/// It decides where blots stand and what gates offer. Never use it for anything that has to be secret.
nonisolated struct FlockRandom: RandomNumberGenerator, Codable, Equatable {
    /// The place in the sequence.
    private var state: UInt64

    /// Creates a sequence.
    ///
    /// - Parameter seed: Where to begin. The same seed gives the same game.
    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9e37_79b9_7f4a_7c15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xbf58_476d_1ce4_e5b9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94d0_49bb_1331_11eb
        return mixed ^ (mixed >> 31)
    }
}
