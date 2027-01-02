import SwiftUI

/// A fixed time in large, thin figures and the date.
struct StartPageTitle: View {
    let isDark: Bool
    let compact: Bool

    var body: some View {
        VStack(spacing: compact ? 6 : 12) {
            Text(verbatim: "12:49")
                .font(.system(size: compact ? 54 : 112, weight: .thin))
                .monospacedDigit()
            Text(verbatim: "Wednesday, 16 December")
                .font(.system(size: compact ? 12 : 16, weight: .medium))
        }
        .foregroundStyle(SurfacePalette.primaryText(dark: isDark))
    }
}
