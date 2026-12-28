/// The parts of the bar’s glass.
///
/// The system draws parts with the same color together. When one of them then takes another color, all of them turn
/// white for a moment. So each part has a shade of its own, too small to see.
nonisolated enum BarPart: Int {
    /// The parts. Glass outside the bar is `other`.
    case other, spaces, main, tabs, back, forward, strip, key, carried

    /// How much more of its color the part has.
    var shade: Float { Float(rawValue) * 0.004 }
}
