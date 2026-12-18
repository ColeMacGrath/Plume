import SwiftUI

/// A native symbol and verified host, distinct from any website-supplied message.
struct QuestionHeading: View {
    /// A short localized question.
    let title: LocalizedStringResource
    /// A system symbol selected by the browser.
    let symbol: String
    /// The normalized requesting authority.
    let site: String
    /// Whether to show the domain suffix with the entire host available on hover.
    var compact = false

    @Environment(\.plumeTheme) private var theme
    var body: some View {
        HStack(spacing: Theme.space) {
            Image(systemName: symbol)
                .font(Theme.heading)
                .foregroundStyle(theme.accent)
                .frame(width: Theme.badge, height: Theme.badge)
                .background(theme.selected, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.compact) {
                Text(title).font(Theme.title).accessibilityAddTraits(.isHeader)
                Text(verbatim: site)
                    .font(Theme.host)
                    .lineLimit(compact ? 1 : nil)
                    .truncationMode(.head)
                    .help(Text(verbatim: site))
                    .foregroundStyle(theme.ink)
                    .padding(.horizontal, Theme.gap)
                    .padding(.vertical, Theme.compact)
                    .background(theme.surface, in: RoundedRectangle(cornerRadius: Theme.inset))
                    .textSelection(.enabled)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

#if DEBUG
    #Preview("Camera") { QuestionHeading(title: "Use your camera?", symbol: "video", site: "birds.example") }
    #Preview("Long") {
        QuestionHeading(
            title: "Use your camera?", symbol: "video", site: String(repeating: "notes.", count: 28) + "birds.example")
    }
#endif
