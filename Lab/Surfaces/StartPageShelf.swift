import SwiftUI

/// The shelf as it stands with the pointer in the middle of "Maps".
///
/// The shelf preview also supports interactive magnification.
struct StartPageShelf: View {
    let isDark: Bool
    let reduceTransparency: Bool
    let compact: Bool

    private static let icons: [SurfaceShelfIcon] = [
        .init(id: "mail", symbol: "envelope.fill", color: Color(red: 0.24, green: 0.50, blue: 0.85), side: 62),
        .init(id: "cal", symbol: "calendar", color: Color(red: 0.85, green: 0.33, blue: 0.29), side: 64),
        .init(id: "music", symbol: "music.note", color: Color(red: 0.76, green: 0.25, blue: 0.49), side: 90),
        .init(id: "maps", symbol: "mappin.and.ellipse", color: Color(red: 0.18, green: 0.56, blue: 0.51), side: 108),
        .init(id: "stays", symbol: "house.fill", color: Color(red: 0.54, green: 0.35, blue: 0.24), side: 90),
        .init(id: "trains", symbol: "tram.fill", color: Color(red: 0.24, green: 0.43, blue: 0.54), side: 64),
        .init(id: "film", symbol: "film", color: Color(red: 0.42, green: 0.38, blue: 0.35), side: 62),
        .init(id: "rye", symbol: "sun.max.fill", color: Color(red: 0.66, green: 0.45, blue: 0.17), side: 62),
    ]

    var body: some View {
        HStack(alignment: .bottom, spacing: compact ? 8 : 14) {
            ForEach(Self.icons) { icon in
                StartPageShelfTile(icon: icon, side: compact ? (icon.id == "maps" ? 42 : 30) : icon.side)
                    .overlay(alignment: .top) {
                        if !compact && icon.id == "maps" {
                            HStack(spacing: 8) {
                                Text(verbatim: "Maps").font(.system(size: 16, weight: .semibold))
                                Text(verbatim: "⌘4").font(.system(size: 14, weight: .medium))
                            }
                            .fixedSize()
                            .foregroundStyle(SurfacePalette.primaryText(dark: isDark))
                            // No height, so the label grows upward from the icon's edge, 10 points above it.
                            .frame(height: 0, alignment: .bottom)
                            .offset(y: -10)
                        }
                    }
            }
        }
        .padding(.horizontal, compact ? 14 : 18)
        .padding(.bottom, compact ? 10 : 21)
        .frame(height: compact ? 52 : 176, alignment: .bottom)
        .background(alignment: .bottom) {
            // The plate stays 100 points tall, so the large icons rise above it.
            RoundedRectangle(cornerRadius: compact ? 18 : 30)
                .fill(SurfacePalette.startPageControlFill(dark: isDark, solid: reduceTransparency))
                .strokeBorder(SurfacePalette.edgeBorder(dark: isDark), lineWidth: 1)
                .frame(height: compact ? 52 : 100)
        }
    }
}
