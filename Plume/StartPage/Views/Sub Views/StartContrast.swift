import SwiftUI

/// Extends the fixed sidebar’s regular glass across the start page controls.
struct StartContrast: View {
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        Color.clear
            .glassEffect(.regular.tint(theme.tint), in: RoundedRectangle(cornerRadius: 0))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
