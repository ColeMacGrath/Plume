import SwiftUI

/// Address field pill matching `Look.md` (36 pt high, radius 10).
struct SidebarAddressPill: View {
    let isDark: Bool
    let address: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock")
                .font(.system(size: 11, weight: .medium))
            Text(verbatim: address)
                .font(.system(size: 14))
                .lineLimit(1)
                .minimumScaleFactor(0.9)
            Spacer()
            Image(systemName: "square.and.arrow.up")
                .font(.system(size: 12, weight: .medium))
        }
        .foregroundStyle(SurfacePalette.primaryText(dark: isDark))
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background(SurfacePalette.controlFill(dark: isDark), in: .rect(cornerRadius: 10))
    }
}
