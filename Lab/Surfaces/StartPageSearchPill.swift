import SwiftUI

/// The search field's pill.
struct StartPageSearchPill: View {
    let isDark: Bool
    // The design's translucent fill reduces contrast even over the stronger tint.
    let solid: Bool
    let compact: Bool

    var body: some View {
        HStack(spacing: compact ? 8 : 14) {
            Image(systemName: "magnifyingglass")
            Text(verbatim: "Search or enter address").lineLimit(1)
            Spacer()
            Text(verbatim: "⌘T").font(.system(size: compact ? 11 : 14))
        }
        .font(.system(size: compact ? 12 : 17))
        .foregroundStyle(SurfacePalette.primaryText(dark: isDark))
        .padding(.horizontal, compact ? 14 : 22)
        .frame(height: compact ? 36 : 56)
        .frame(maxWidth: compact ? 320 : 748)
        .background(
            SurfacePalette.startPageControlFill(dark: isDark, solid: solid), in: .capsule
        )
        .overlay { Capsule().strokeBorder(SurfacePalette.edgeBorder(dark: isDark), lineWidth: 1) }
    }
}
