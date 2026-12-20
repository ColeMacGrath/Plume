import SwiftUI

/// Bottom sidebar bar.
struct SidebarFooterBar: View {
    let isDark: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "plus")
                .font(.system(size: 14, weight: .medium))
            Text(verbatim: "New tab")
                .font(.system(size: 14))
            Spacer()
            Text(verbatim: "⌘T")
                .font(.system(size: 13))
                .foregroundStyle(SurfacePalette.faintText(dark: isDark))
            Image(systemName: "rectangle.split.2x1")
                .font(.system(size: 13))
            Image(systemName: "arrow.down.to.line")
                .font(.system(size: 13))
        }
        .foregroundStyle(SurfacePalette.primaryText(dark: isDark))
        .padding(.horizontal, 8)
        .frame(height: 32)
    }
}
