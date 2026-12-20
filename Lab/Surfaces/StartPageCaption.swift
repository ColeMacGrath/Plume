import SwiftUI

/// The option's name and API under a small sample.
struct StartPageCaption: View {
    let title: String
    let note: String
    let isDark: Bool
    let reduceTransparency: Bool

    var body: some View {
        VStack(spacing: 2) {
            Text(verbatim: title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(SurfacePalette.primaryText(dark: isDark))
            Text(verbatim: note)
                .font(.system(size: 10))
                .foregroundStyle(SurfacePalette.secondaryText(dark: isDark))
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            SurfacePalette.solidSidebar(dark: isDark).opacity(reduceTransparency ? 1.0 : 0.78), in: .capsule)
    }
}
