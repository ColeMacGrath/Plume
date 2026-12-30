import SwiftUI

/// One result of the search card.
struct SearchRow: View {
    /// What was found.
    let match: CommandMatch
    /// The window.
    let stage: Stage
    /// Runs when a person chooses it.
    let choose: (CommandMatch) -> Void
    @Environment(\.dynamicTypeSize) private var size

    private var detail: String { match.host.isEmpty ? match.source : match.host }
    /// Only a title that is the site itself says enough.
    ///
    /// A page chooses its title, so a site inside it proves nothing and its end may not even be on screen.
    private var isSite: Bool { match.title == detail }

    var body: some View {
        Button {
            choose(match)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: match.symbol == "macwindow" ? "square.on.square" : match.symbol)
                    .spaceInk(stage.browser.space.color)
                    .frame(minWidth: 26)
                let words =
                    size.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 8))
                words {
                    Text(verbatim: match.title)
                        .lineLimit(size.isAccessibilitySize ? 2 : 1)
                        .truncationMode(isSite ? .head : .tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !isSite {
                        Text(verbatim: detail)
                            .font(.footnote)
                            .muted()
                            .lineLimit(1)
                            .truncationMode(.head)
                            .frame(
                                maxWidth: size.isAccessibilitySize ? .infinity : 150,
                                alignment: size.isAccessibilitySize ? .leading : .trailing
                            )
                            .fixedSize(horizontal: !size.isAccessibilitySize, vertical: false)
                    }
                }
            }
            .frame(minHeight: 48)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text(verbatim: match.source))
    }
}

#if DEBUG
    #Preview {
        TouchPreview { stage in
            VStack {
                SearchRow(match: .example(title: "Birds", host: "birds.example"), stage: stage) { _ in }
                SearchRow(
                    match: .example(
                        title: "birds.example has a title that is much longer than one line can show",
                        host: "a-very-long-name.nests.example"), stage: stage
                ) { _ in }
            }
            .padding()
        }
    }
#endif
