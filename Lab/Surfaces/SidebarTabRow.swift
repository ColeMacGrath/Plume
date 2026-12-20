import SwiftUI

/// One tab row matching `Look.md` (32 pt high, 18 pt icon, radius 8, nested +16 pt).
struct SidebarTabRow: View {
    let tab: SurfaceSampleTab
    let isSelected: Bool
    let isDark: Bool

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: tab.symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(tab.isOpen ? Color.white : SurfacePalette.inactivePinText(dark: isDark))
                .frame(width: 18, height: 18)
                .background(
                    tab.isOpen ? tab.color : SurfacePalette.primaryText(dark: isDark).opacity(isDark ? 0.16 : 0.12),
                    in: .rect(cornerRadius: 5))
            Text(verbatim: tab.title)
                .font(.system(size: 14, weight: isSelected ? .semibold : (tab.isOpen ? .medium : .regular)))
                .foregroundStyle(
                    tab.isOpen ? SurfacePalette.primaryText(dark: isDark) : SurfacePalette.inactivePinText(dark: isDark)
                )
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.leading, tab.isNested ? 24 : 8)
        .padding(.trailing, 8)
        .frame(height: 32)
        .background(isSelected ? SurfacePalette.selectedRow(dark: isDark) : .clear, in: .rect(cornerRadius: 8))
    }
}
