import SwiftUI

/// Shows all six public start-page options in a scrollable 3 × 2 grid over the same behind-window backdrop.
struct StartPageComparisonGrid: View {
    let isDark: Bool
    let reduceTransparency: Bool

    private static let columns = [
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14),
    ]

    var body: some View {
        ScrollView(.vertical) {
            GlassEffectContainer(spacing: 0) {
                LazyVGrid(columns: Self.columns, spacing: 14) {
                    ForEach(StartPageSurfaceOption.allCases) { option in
                        StartPageSampleView(
                            option: option,
                            isDark: isDark,
                            reduceTransparency: reduceTransparency,
                            compact: true,
                            cornerRadius: 16
                        )
                        .frame(height: 360)
                    }
                }
                .padding(16)
            }
        }
        .scrollIndicators(.visible)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
