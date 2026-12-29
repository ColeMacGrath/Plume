import SwiftUI

/// Shows quieter words in Plume’s own muted ink.
private struct MutedText: ViewModifier {
    @Environment(\.plumeTheme) private var theme

    func body(content: Content) -> some View { content.foregroundStyle(theme.muted) }
}

extension View {
    /// Shows quieter words that stay easy to read.
    ///
    /// The system’s secondary gray has only about 3.3:1 on iPhone and iPad. ``Theme/muted`` has at least 7:1.
    ///
    /// - Returns: The view in the muted ink of its appearance.
    func muted() -> some View { modifier(MutedText()) }

    /// Keeps the header or footer of a list section easy to read on iPhone and iPad.
    ///
    /// The Mac’s own headers are readable already and stay as they are.
    ///
    /// - Returns: The view, muted on iPhone and iPad.
    func sectionText() -> some View {
        #if os(iOS)
            muted()
        #else
            self
        #endif
    }
}
