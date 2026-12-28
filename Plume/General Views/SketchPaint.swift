import SwiftUI

/// A color or gradient that a drawing asks for by its role, so one drawing works in both appearances.
nonisolated enum SketchPaint {
    /// The front of a letter, page or file.
    case paper
    /// A fold or a part of the paper turned away from the light.
    case paperShade
    /// The outline of paper.
    case paperEdge
    /// Pencil lines and dashed outlines.
    case pencil
    /// Metal parts.
    case metal
    /// The color of text.
    case ink
    /// The accent color of the theme.
    case accent
    /// The pale ground behind a drawing.
    case wash
    /// The contact shadow under an object.
    case shade
    /// The warm sun.
    case sun
    /// Warnings.
    case warning
    /// One of three strangers, from 0 to 2.
    case stranger(Int)
    /// A reflection along the edge of glass.
    case faint
    /// The same color in both appearances, as `0xRRGGBB`.
    case solid(UInt32)
    /// The same gradient in both appearances, across the bounds of the shape.
    case blend(SketchBlend)

    /// Resolves the paint for one shape.
    ///
    /// - Parameters:
    ///   - theme: The colors of the current appearance.
    ///   - rect: The bounds of the shape before it is turned or scaled.
    /// - Returns: The shading for a graphics context.
    @MainActor func shading(_ theme: Theme, in rect: CGRect) -> GraphicsContext.Shading {
        switch self {
        case .paper: .color(theme.paper)
        case .paperShade: .color(theme.paperShade)
        case .paperEdge: .color(theme.paperEdge)
        case .pencil: .color(theme.pencil)
        case .metal: .color(theme.metal)
        case .ink: .color(theme.ink)
        case .accent: .color(theme.accent)
        case .wash: .color(theme.accent.opacity(theme.dark ? 0.10 : 0.13))
        case .shade: .color(theme.dark ? .black.opacity(0.34) : theme.ink.opacity(0.13))
        case .sun: .color(Theme.sun)
        case .warning: .color(theme.hangUp)
        case .stranger(let number): .color(Color(rgb: Self.strangers(dark: theme.dark)[number % 3]))
        case .faint: .color(.white.opacity(0.4))
        case .solid(let value): .color(Color(rgb: value))
        case .blend(let blend): blend.shading(in: rect)
        }
    }

    private static func strangers(dark: Bool) -> [UInt32] {
        dark ? [0x8296a0, 0x9aacb5, 0x6b7f89] : [0x5b7078, 0x485c64, 0x74888f]
    }
}

nonisolated extension Color {
    /// Creates an opaque sRGB color from the notation used by the artwork.
    ///
    /// - Parameter rgb: The color as `0xRRGGBB`.
    init(rgb: UInt32) {
        self.init(
            .sRGB, red: Double(rgb >> 16 & 0xff) / 255, green: Double(rgb >> 8 & 0xff) / 255,
            blue: Double(rgb & 0xff) / 255)
    }
}
