import SwiftUI

/// Asks before a rule change reloads open pages, next to the control that made it.
struct ProxyReloadQuestion: View {
    /// How many open pages the waiting change reloads.
    let pages: Int
    /// Receives true to apply the change.
    let answer: (Bool) -> Void
    @Environment(\.plumeTheme) private var theme
    @FocusState private var cancelling: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            Label("This change reloads \(pages) open pages.", systemImage: "arrow.clockwise")
                .font(Theme.body.weight(.semibold))
            Text("Their connections still use the old route. Text you haven’t sent is lost, and calls end.")
                .font(.callout)
                .foregroundStyle(theme.muted)
            HStack(spacing: Theme.gap) {
                Button("Cancel") { answer(false) }
                    .focused($cancelling)
                    .accessibilityIdentifier("cancelProxyChange")
                Button("Apply and Reload") { answer(true) }
                    .buttonStyle(.borderedProminent)
                    .tint(theme.accent)
                    .foregroundStyle(theme.surface)
                    .accessibilityIdentifier("applyProxyChange")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.space)
        .background(theme.field, in: RoundedRectangle(cornerRadius: Theme.cardRadius))
        .accessibilityElement(children: .contain)
        .onAppear {
            cancelling = true
            AccessibilityNotification.Announcement(String(localized: "This change reloads \(pages) open pages.")).post()
        }
    }
}

#if DEBUG
    #Preview("One") { ProxyReloadQuestion(pages: 1) { _ in }.padding().frame(width: 420) }
    #Preview("Many") { ProxyReloadQuestion(pages: 24) { _ in }.padding().frame(width: 320) }
#endif
