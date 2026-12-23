import SwiftUI

/// Focuses the single address field while the sidebar is visible on a new tab.
struct StartHeader: View {
    /// Sends keyboard input to the central search field.
    let focus: () -> Void
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Theme.space) {
                Rectangle().fill(.clear).contentShape(Rectangle()).gesture(WindowDragGesture())
                    .accessibilityHidden(true)
                Image(systemName: "arrow.backward").accessibilityHidden(true)
                Image(systemName: "arrow.forward").accessibilityHidden(true)
            }
            .foregroundStyle(theme.inactive)
            .frame(height: Theme.header)
            .padding(.trailing, Theme.indent)
            Button(action: focus) {
                Label("Search or URL", systemImage: "magnifyingglass")
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Theme.inset)
                    .frame(height: Theme.site)
                    .background(theme.field, in: RoundedRectangle(cornerRadius: Theme.siteRadius))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Search or enter address")
        }
        .padding(.horizontal, Theme.inset)
    }
}
