import CoreGraphics

/// The outline of the sheet at one moment, worked out once for each frame.
///
/// The formulas are the approved ones from `Design/measurements`.
struct GenieShape: Equatable {
    /// The top edge.
    let top: Double
    /// The bottom edge.
    let bottom: Double
    /// The height where the sides have reached the icon.
    let neck: Double
    /// How strongly the sides are pulled toward the icon, from 0 to 1.
    let pull: Double
    /// The left side of the narrow end.
    let left: Double
    /// The right side of the narrow end.
    let right: Double
    /// How visible the sheet is.
    let opacity: Double
    /// How visible the icon on top of the sheet is.
    let iconOpacity: Double
    /// How dark the shadow is.
    var shadow: Double { 0.45 * pull }

    /// Works out the outline.
    ///
    /// - Parameters:
    ///   - progress: 0 at the icon, 1 when the sheet fills its place, more while it bounces.
    ///   - icon: The icon, in the same coordinates as the sheet's place.
    ///   - size: The size of the sheet's place.
    ///   - tuning: The owner's numbers.
    init(progress: Double, icon: CGRect, size: CGSize, tuning: GenieTuning) {
        func part(_ value: Double) -> Double { min(1, max(0, value)) }
        func mix(_ start: Double, _ end: Double, _ amount: Double) -> Double { start + (end - start) * amount }

        let rise = 1 - pow(1 - part(progress / 0.62), 2.4)
        let time = part((progress - 0.3) / 0.7)
        let eased = time < 0.5 ? 4 * pow(time, 3) : 1 - pow(2 - 2 * time, 3) / 2
        let spread = eased - tuning.rebound(after: (progress - 1) * tuning.milliseconds / 1000)

        top = mix(icon.minY + 0.2 * icon.height, 0, rise)
        bottom = mix(icon.minY + 0.8 * icon.height, size.height, spread)
        neck = icon.minY + 0.35 * icon.height
        pull = 1 - spread
        left = icon.minX + 0.2 * icon.width
        right = icon.minX + 0.8 * icon.width
        opacity = part(progress / 0.08)
        iconOpacity = part(1 - 7 * eased)
    }
}
