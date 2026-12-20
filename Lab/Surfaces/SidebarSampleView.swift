import SwiftUI

/// Renders Plume's Smoke sidebar content over one surface option.
struct SidebarSampleView: View {
    /// Surface option being rendered.
    let option: SidebarSurfaceOption
    /// Whether dark mode is active.
    let isDark: Bool
    /// Whether to wash the sidebar with the open page's teal color.
    let showPageTint: Bool
    /// Whether a website is active (highlights the selected tab and shows its domain).
    let hasActiveWebsite: Bool
    /// Whether Reduce Transparency is active.
    let reduceTransparency: Bool
    /// Corner radius for the sidebar container.
    let cornerRadius: CGFloat
    /// Whether to show the option title and API caption at the bottom.
    let showCaption: Bool
    /// Whether to draw stand-in traffic lights (only in side-by-side comparison cards).
    let showWindowDots: Bool

    var body: some View {
        SidebarSurface(
            option: option, isDark: isDark, showPageTint: showPageTint, reduceTransparency: reduceTransparency,
            cornerRadius: cornerRadius
        ) {
            VStack(alignment: .leading, spacing: 0) {
                SidebarHeaderRow(isDark: isDark, showWindowDots: showWindowDots)
                SidebarAddressPill(
                    isDark: isDark, address: hasActiveWebsite ? "tidewater.example" : "Search or enter address"
                )
                .padding(.top, 10)
                HStack(spacing: 6) {
                    Text(verbatim: "Personal")
                        .font(.system(size: 22, weight: .bold))
                        .tracking(-0.4)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(SurfacePalette.primaryText(dark: isDark))
                .padding(.horizontal, 8)
                .padding(.top, 24)

                VStack(spacing: 2) {
                    ForEach(SurfaceSampleTab.pinned) { tab in
                        SidebarTabRow(tab: tab, isSelected: hasActiveWebsite && tab.isDefaultSelected, isDark: isDark)
                    }
                }
                .padding(.top, 16)

                Rectangle()
                    .fill(SurfacePalette.thinLine(dark: isDark))
                    .frame(height: 1)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 10)

                VStack(spacing: 2) {
                    ForEach(SurfaceSampleTab.open) { tab in
                        SidebarTabRow(tab: tab, isSelected: hasActiveWebsite && tab.isDefaultSelected, isDark: isDark)
                    }
                }

                Spacer(minLength: 8)

                SidebarFooterBar(isDark: isDark)

                if showCaption {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: option.title)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(SurfacePalette.primaryText(dark: isDark))
                        Text(verbatim: option.apiNote)
                            .font(.system(size: 10))
                            .foregroundStyle(SurfacePalette.secondaryText(dark: isDark))
                            .lineLimit(2)
                    }
                    .padding(.top, 8)
                    .padding(.horizontal, 6)
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 12)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: "\(option.title) sidebar sample"))
            .accessibilityAddTraits(.isImage)
        }
        .overlay {
            if cornerRadius > 0 && (reduceTransparency || (option != .swiftUIGlass && option != .appKitGlass)) {
                RoundedRectangle(cornerRadius: cornerRadius)
                    .strokeBorder(SurfacePalette.thinLine(dark: isDark), lineWidth: 1)
            }
        }
    }
}
