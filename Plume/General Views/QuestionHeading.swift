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

    /// Inserts display-only break opportunities so a renderer cannot hyphenate a long authority.
    ///
    /// - Parameter host: A verified ASCII authority.
    /// - Returns: The display label only. Never copy it or use it as a navigation target.
    static func wrapped(_ host: String) -> String {
        host.count > 24 ? host.map(String.init).joined(separator: "\u{200B}") : host
    }

    @Environment(\.plumeTheme) private var theme
    var body: some View {
        HStack(alignment: .top, spacing: Theme.inset) {
            Image(systemName: symbol)
                .font(Theme.date)
                .foregroundStyle(theme.accent)
                .frame(width: Theme.badge, height: Theme.badge)
                .background(theme.selected, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.compact) {
                Text(title)
                    .font(Theme.questionTitle)
                    .lineLimit(nil)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(verbatim: compact ? site : Self.wrapped(site))
                    .accessibilityLabel(Text(verbatim: site))
                    .font(.callout.monospaced().weight(.medium))
                    .lineLimit(compact ? 1 : nil)
                    .truncationMode(.head)
                    .help(Text(verbatim: site))
                    .foregroundStyle(theme.ink)
                    .padding(.horizontal, Theme.gap)
                    .padding(.vertical, Theme.hair)
                    .background(theme.surface, in: RoundedRectangle(cornerRadius: Theme.inset))
                    .textSelection(.disabled)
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
