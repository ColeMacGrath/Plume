import SwiftUI

/// Marks the main action of a question or a sheet with one color that keeps its label readable.
///
/// The system fills a prominent button with the accent color of the Mac, where white text can fall to 3 to 1.
private struct ProminentButton: ViewModifier {
    @Environment(\.isEnabled) private var enabled

    func body(content: Content) -> some View {
        content
            .buttonStyle(.glassProminent)
            .tint(Theme.action)
            .foregroundStyle(enabled ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
    }
}

extension View {
    /// Draws a button as the main action.
    func prominent() -> some View { modifier(ProminentButton()) }
}
