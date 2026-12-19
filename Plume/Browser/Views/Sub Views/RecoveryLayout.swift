import SwiftUI

/// A centered recovery page that grows to fit its translated text and scrolls from the top when necessary.
struct RecoveryLayout<Content: View>: View {
    /// The browser’s localized explanation of the problem.
    let title: LocalizedStringResource
    /// The system symbol for this failure.
    let symbol: String
    /// Additional context and safe actions for this page.
    @ViewBuilder let content: () -> Content
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.indent) {
                Coast()
                HStack(alignment: .firstTextBaseline, spacing: Theme.gap) {
                    Image(systemName: symbol)
                        .accessibilityHidden(true)
                    Text(title)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("recoveryHeading")
                }
                .font(Theme.heading)
                content()
            }
            .frame(maxWidth: Theme.recoveryWidth)
            .lineLimit(nil)
            .multilineTextAlignment(.center)
            .foregroundStyle(theme.ink)
            .padding(Theme.outer)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .scrollBounceBehavior(.basedOnSize)
        .background(theme.surface)
    }
}
