import SwiftUI

/// Renders Plume's clear start page content over one surface option.
struct StartPageSampleView: View {
    @Environment(\.usesReadableTint) private var usesReadableTint

    /// Start-page surface option being rendered.
    let option: StartPageSurfaceOption
    /// Whether dark mode is active.
    let isDark: Bool
    /// Whether Reduce Transparency is active.
    let reduceTransparency: Bool
    /// Compact card mode for the side-by-side grid, or full scale for full-window preview.
    let compact: Bool
    /// Corner radius for the surface container.
    let cornerRadius: CGFloat

    var body: some View {
        StartPageSurface(
            option: option, isDark: isDark, reduceTransparency: reduceTransparency, cornerRadius: cornerRadius
        ) {
            VStack(spacing: 0) {
                Spacer(minLength: compact ? 14 : 40)
                StartPageTitle(isDark: isDark, compact: compact)
                StartPageSearchPill(isDark: isDark, solid: reduceTransparency || usesReadableTint, compact: compact)
                    .padding(.top, compact ? 16 : 30)
                StartPageShelf(isDark: isDark, reduceTransparency: reduceTransparency, compact: compact)
                    .padding(.top, compact ? 14 : 26)
                Spacer(minLength: compact ? 10 : 40)
                if compact {
                    StartPageCaption(
                        title: option.title, note: option.apiNote, isDark: isDark,
                        reduceTransparency: reduceTransparency
                    )
                    .padding(.bottom, 10)
                }
            }
            .padding(.horizontal, compact ? 16 : 36)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: "\(option.title) start page sample"))
            .accessibilityAddTraits(.isImage)
        }
        .overlay {
            if cornerRadius > 0 && (reduceTransparency || (option != .swiftUIGlassClear && option != .appKitGlassClear))
            {
                RoundedRectangle(cornerRadius: cornerRadius)
                    .strokeBorder(SurfacePalette.edgeBorder(dark: isDark).opacity(0.6), lineWidth: 1)
            }
        }
    }
}
