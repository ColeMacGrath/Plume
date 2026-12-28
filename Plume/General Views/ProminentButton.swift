import SwiftUI

/// Marks the main action of a question or a sheet with one color that keeps its label readable.
///
/// The system fills a prominent button with the accent color of the Mac, where white text can fall to 3 to 1.
/// In a window behind others the Mac takes the color away, so the label can’t stay white there.
private struct ProminentButton: ViewModifier {
    @Environment(\.isEnabled) private var enabled
    #if os(macOS)
        @Environment(\.appearsActive) private var active
    #endif

    private var label: AnyShapeStyle {
        guard enabled else { return AnyShapeStyle(.secondary) }
        #if os(macOS)
            guard active else { return AnyShapeStyle(.primary) }
        #endif
        return AnyShapeStyle(.white)
    }

    func body(content: Content) -> some View {
        content
            .buttonStyle(.glassProminent)
            .tint(Theme.action)
            .foregroundStyle(label)
    }
}

extension View {
    /// Draws a button as the main action.
    func prominent() -> some View { modifier(ProminentButton()) }
}
