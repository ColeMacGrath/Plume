import SwiftUI

extension SpaceTint {
    /// The swatch used for the profile marker and tinted material.
    var color: Color {
        if let rgb {
            return Color(
                .sRGB, red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255,
                blue: Double(rgb & 255) / 255)
        }
        return switch self {
        case .lagoon: Color(.sRGB, red: 0.10, green: 0.44, blue: 0.42)
        case .ocean: Color(.sRGB, red: 0.11, green: 0.37, blue: 0.67)
        case .iris: Color(.sRGB, red: 0.43, green: 0.30, blue: 0.72)
        case .amber: Color(.sRGB, red: 0.67, green: 0.35, blue: 0.06)
        case .forest: Color(.sRGB, red: 0.20, green: 0.42, blue: 0.21)
        case .sky: Color(.sRGB, red: 0.04, green: 0.42, blue: 0.55)
        case .plum: Color(.sRGB, red: 0.58, green: 0.24, blue: 0.55)
        case .clay: Color(.sRGB, red: 0.68, green: 0.26, blue: 0.16)
        case .slate: Color(.sRGB, red: 0.32, green: 0.37, blue: 0.43)
        case .rose: Color(.sRGB, red: 0.68, green: 0.19, blue: 0.37)
        default: .accentColor
        }
    }

    /// The spoken name of this accent.
    var title: LocalizedStringResource {
        switch self {
        case .lagoon: "Lagoon"
        case .ocean: "Ocean"
        case .iris: "Iris"
        case .amber: "Amber"
        case .rose: "Rose"
        case .forest: "Forest"
        case .sky: "Sky"
        case .plum: "Plum"
        case .clay: "Clay"
        case .slate: "Slate"
        default: "Custom color"
        }
    }
}

extension Color {
    /// Chooses black or white for a glyph on an opaque space swatch.
    var swatchInk: Color {
        let value = resolve(in: EnvironmentValues())
        let light = 0.2126 * value.linearRed + 0.7152 * value.linearGreen + 0.0722 * value.linearBlue
        return light > 0.179 ? .black : .white
    }

    /// Preserves the palette’s existing ink and limits the luminance of custom extremes.
    ///
    /// - Parameter scheme: The surrounding system appearance.
    /// - Returns: A tint with at least 4.5 to 1 contrast on the supported system surfaces.
    func readable(in scheme: ColorScheme) -> Color {
        let dark = scheme == .dark
        let ink = mix(with: dark ? .white : .black, by: dark ? 0.55 : 0.15, in: .device)
        let value = ink.resolve(in: EnvironmentValues())
        let light = 0.2126 * value.linearRed + 0.7152 * value.linearGreen + 0.0722 * value.linearBlue
        // Bound against the brightest dark row (#3a3a3a) and darkest light row (#e4e4e4).
        guard dark ? light < 0.38 : light > 0.126 else { return ink }
        let scale = dark ? (1 - 0.38) / (1 - light) : 0.126 / light
        let offset = dark ? 1 - scale : 0
        return Color(
            .sRGBLinear, red: Double(value.linearRed * scale + offset),
            green: Double(value.linearGreen * scale + offset), blue: Double(value.linearBlue * scale + offset))
    }
}
