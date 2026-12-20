import SwiftUI

/// The space's name and the date.
struct StartPageTitle: View {
    let isDark: Bool
    let compact: Bool

    var body: some View {
        VStack(spacing: compact ? 6 : 12) {
            Text(verbatim: "Personal")
                .font(.system(size: compact ? 34 : 62, weight: .bold))
                .tracking(compact ? -1.2 : -2.5)
            Text(verbatim: "Wednesday, 16 December")
                .font(.system(size: compact ? 12 : 16, weight: .medium))
        }
        .foregroundStyle(SurfacePalette.primaryText(dark: isDark))
    }
}
