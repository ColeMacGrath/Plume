import SwiftUI

/// Top controls row inside the sample sidebar.
struct SidebarHeaderRow: View {
    let isDark: Bool
    let showWindowDots: Bool

    var body: some View {
        HStack {
            if showWindowDots {
                HStack(spacing: 8) {
                    Circle().fill(Color(red: 1.0, green: 0.37, blue: 0.34)).frame(width: 12, height: 12)
                    Circle().fill(Color(red: 1.0, green: 0.74, blue: 0.18)).frame(width: 12, height: 12)
                    Circle().fill(Color(red: 0.16, green: 0.78, blue: 0.25)).frame(width: 12, height: 12)
                }
                .padding(.leading, 4)
            }
            Spacer()
            HStack(spacing: 12) {
                Image(systemName: "sidebar.left")
                Image(systemName: "chevron.left")
                Image(systemName: "chevron.right")
            }
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(SurfacePalette.primaryText(dark: isDark))
            .padding(.trailing, 6)
        }
        .frame(height: 32)
    }
}
