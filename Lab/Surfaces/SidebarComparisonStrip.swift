import SwiftUI

/// Shows all six public sidebar options side by side over the same behind-window backdrop.
struct SidebarComparisonStrip: View {
    let isDark: Bool
    let showPageTint: Bool
    let reduceTransparency: Bool

    var body: some View {
        ScrollView([.horizontal, .vertical]) {
            GlassEffectContainer(spacing: 0) {
                HStack(spacing: 12) {
                    ForEach(SidebarSurfaceOption.allCases) { option in
                        SidebarSampleView(
                            option: option,
                            isDark: isDark,
                            showPageTint: showPageTint,
                            hasActiveWebsite: true,
                            reduceTransparency: reduceTransparency,
                            cornerRadius: 16,
                            showCaption: true,
                            showWindowDots: true
                        )
                        .frame(width: 248)
                    }
                }
                .padding(16)
            }
            .frame(minHeight: 740)
        }
        .scrollIndicators(.visible)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
