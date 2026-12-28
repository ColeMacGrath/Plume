import SwiftUI

/// The name of the app beside the feather of its icon, at the top of General settings.
struct SettingsBanner: View {
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        Text("Plume")
            .font(Theme.name)
            .tracking(Theme.nameTracking)
            .foregroundStyle(theme.ink)
            .padding(.horizontal, Theme.outer)
            .frame(maxWidth: .infinity, minHeight: Theme.banner, alignment: .leading)
            .background {
                // The light and dark backgrounds of the app icon.
                LinearGradient(
                    colors: theme.dark
                        ? [Color(rgb: 0x2b1c6e), Color(rgb: 0x0b0824)] : [Color(rgb: 0xfbfdff), Color(rgb: 0xdbe5f0)],
                    startPoint: .top, endPoint: .bottom)
            }
            .overlay(alignment: .trailing) {
                SketchMarks(marks: Self.feather, bounds: CGRect(x: 0, y: 0, width: 330, height: Theme.banner))
                    .frame(width: 330, height: Theme.banner)
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
            .clipShape(.rect(cornerRadius: Theme.cardRadius))
    }

    /// The icon’s feather lies on its side and reaches past the edge, so its strands stay large.
    private static let feather = Feather.held(x: 178, y: 78, turned: 38, scale: 0.36)
}

#if DEBUG
    #Preview { SettingsBanner().padding().frame(width: 660) }
#endif
