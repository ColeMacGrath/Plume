import SwiftUI

extension SpaceTint {
    /// The swatch used for the profile marker and tinted material.
    var color: Color {
        switch self {
        case .lagoon: Color(.sRGB, red: 0.10, green: 0.44, blue: 0.42)
        case .ocean: Color(.sRGB, red: 0.11, green: 0.37, blue: 0.67)
        case .iris: Color(.sRGB, red: 0.43, green: 0.30, blue: 0.72)
        case .amber: Color(.sRGB, red: 0.67, green: 0.35, blue: 0.06)
        case .rose: Color(.sRGB, red: 0.68, green: 0.19, blue: 0.37)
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
        }
    }
}
