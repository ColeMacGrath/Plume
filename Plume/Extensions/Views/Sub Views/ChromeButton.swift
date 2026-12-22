import SwiftUI

/// One extension’s button beside the puzzle piece, with the icon and badge it chose for this page.
struct ChromeButton: View {
    /// The installed extension.
    let item: ChromeStore.Item
    /// The visible page.
    let page: PageNavigation
    /// Opens the popup, or tells the extension about the click.
    let open: (ChromeExtension) -> Void
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        let button = ChromeTabs.shared.button(item.current, on: page)
        let title = button.title ?? item.details.name
        Button {
            open(item.current)
        } label: {
            ChromeIcon(data: button.icon ?? item.icon, side: Theme.icon)
                .overlay(alignment: .bottomTrailing) {
                    if !button.badge.isEmpty {
                        Text(verbatim: button.badge)
                            .font(.caption2.weight(.semibold)).monospacedDigit().lineLimit(1)
                            .padding(.horizontal, Theme.hair)
                            .foregroundStyle(theme.surface).background(theme.ink, in: .capsule)
                            .fixedSize()
                            .offset(x: Theme.status, y: Theme.compact)
                    }
                }
                .contentShape(.rect)
        }
        .disabled(!button.enabled)
        .help(Text(verbatim: title))
        .accessibilityLabel(Text(verbatim: item.details.name))
        .accessibilityValue(Text(verbatim: button.badge))
    }
}
