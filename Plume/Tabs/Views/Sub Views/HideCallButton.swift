import SwiftUI

/// Puts the floating controls of one call away.
///
/// The call itself goes on.
struct HideCallButton: View {
    /// The calling document.
    let call: PageNavigation
    /// Its verified site, never the title a page chose for itself.
    let site: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(macOS)
        private static let side = Theme.row
        private static let hint: LocalizedStringKey = "The call goes on. End it from its tab in the sidebar."
    #else
        // A finger needs more room than a pointer.
        private static let side: CGFloat = 44
        private static let hint: LocalizedStringKey = "The call goes on. End it from More or from its tab."
    #endif

    var body: some View {
        Button {
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.2)) { call.hidesCall = true }
        } label: {
            Image(systemName: "eye.slash")
                .frame(width: Self.side, height: Self.side)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Hide call controls for \(site)"))
        .accessibilityHint(Self.hint)
        .accessibilityIdentifier("hide-call")
        .help(Self.hint)
    }
}
