import SwiftUI

/// Identifies the ordinary space affected by a Settings pane without using its name as a key.
struct SettingsSpace: View {
    /// The name of the ordinary space that owns the visible controls.
    let name: String
    @Environment(\.plumeTheme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        HStack(spacing: Theme.gap) {
            Image(systemName: "square.stack.3d.up").accessibilityHidden(true)
            Text(verbatim: name).lineLimit(1).truncationMode(.middle)
                .privacySensitive()
                .help(Text(verbatim: name))
        }
        .font(.body.weight(.semibold))
        .foregroundStyle(theme.ink)
        .padding(.horizontal, Theme.space)
        .frame(height: Theme.row)
        .background {
            Capsule()
                .fill(opaque || theme.increased ? theme.field : Color.clear)
                .glassEffect(opaque || theme.increased ? .identity : .regular.tint(theme.tint), in: Capsule())
                .accessibilityHidden(true)
        }
    }
}
