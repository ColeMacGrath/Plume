import SwiftUI

/// One result of the search card.
struct SearchRow: View {
    /// What was found.
    let match: CommandMatch
    /// The window.
    let stage: Stage
    /// Runs when a person chooses it.
    let choose: (CommandMatch) -> Void

    private var detail: String { match.host.isEmpty ? match.source : match.host }

    var body: some View {
        Button {
            choose(match)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: match.symbol == "macwindow" ? "square.on.square" : match.symbol)
                    .foregroundStyle(stage.browser.space.color)
                    .frame(width: 26)
                Text(verbatim: match.title).lineLimit(1)
                Spacer(minLength: 8)
                if !match.title.contains(detail) {
                    Text(verbatim: detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                        .frame(maxWidth: 130, alignment: .trailing)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .frame(minHeight: 48)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text(verbatim: match.source))
    }
}
