/// What the flock writes with.
///
/// Every opened letter brings the next one, so the tools keep changing during a game.
nonisolated enum FlockTool: Int, Codable, CaseIterable {
    /// The flock's own quills.
    case quill
    /// Lances that go straight through every blot in their way.
    case pen
    /// Wide strokes of wet paint, which slow the ink that they touch.
    case brush
    /// Heavy balls that fly over the first blots and blast whole groups away.
    case cannon

    /// The tool in the next letter.
    ///
    /// After the last one comes the pen again, never the quill.
    var next: FlockTool { FlockTool(rawValue: rawValue + 1) ?? .pen }

    /// The seconds between two rows.
    ///
    /// A slow tool puts more into every row, so it isn't weaker for it.
    var pause: Float { [0.16, 0.26, 0.2, 0.45][rawValue] }

    /// The drops in one row.
    var columns: Int { [5, 3, 9, 1][rawValue] }

    /// How far a row reaches, compared with the width of the flock.
    var spread: Float { [0.8, 0.6, 1.35, 0][rawValue] }

    /// The hits that a feather gives in a second, before any letter.
    ///
    /// A tool whose effect helps a lot gives a few less.
    var force: Float { [1.6, 1.4, 1.5, 1.6][rawValue] }

    /// How far around its landing place a ball hits.
    static let blast: Float = 0.9
    /// The seconds that a ball flies.
    static let flight: Float = 0.55

    /// The solid that every feather holds, or nil for its own quill.
    var solid: FlockSolid? { [nil, .pen, .brush, .cannon][rawValue] }

    /// The color of the drops and of the tool as six hexadecimal digits.
    var tint: UInt32 { [0xffb52e, 0x24b8ff, 0xff4fa8, 0x8a4dff][rawValue] }

    /// Half of the width and half of the length of a drop.
    var drop: (width: Float, length: Float) {
        switch self {
        case .quill: (0.030, 0.36)
        case .pen: (0.075, 1.25)
        case .brush: (0.055, 0.30)
        case .cannon: (0.17, 0.24)
        }
    }
}
