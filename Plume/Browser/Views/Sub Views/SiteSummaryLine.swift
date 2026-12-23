import SwiftUI

/// The page’s title over its verified host, inside the address card.
///
/// A page writes its own title. The host below comes from the committed address and always stays visible, and a title
/// that looks like another address or a lock never takes its place.
struct SiteSummaryLine: View {
    /// The page’s own title, already cleaned and bounded.
    let title: String?
    /// The committed authority.
    let authority: String
    /// Whether the connection has transport evidence.
    let secure: Bool
    /// Starts editing the address.
    let edit: () -> Void
    @Environment(\.plumeTheme) private var theme

    private var host: some View {
        // The end of a host decides who owns it.
        Text(verbatim: authority).truncationMode(.head)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.rule) {
            Text(verbatim: PageDecoration.cardTitle(title, site: authority))
                .font(Theme.body.weight(.semibold))
                .truncationMode(.tail)
            Group {
                if secure {
                    HStack(spacing: Theme.compact) {
                        Image(systemName: "lock.fill").imageScale(.small).foregroundStyle(theme.muted)
                            .accessibilityHidden(true)
                        host
                    }
                } else {
                    // A whole host says more than the words, so a narrow card keeps the symbol instead.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: Theme.compact) {
                            Text("Not secure").foregroundStyle(theme.hangUp)
                            host
                        }
                        HStack(spacing: Theme.compact) {
                            Image(systemName: "exclamationmark.triangle.fill").imageScale(.small)
                                .foregroundStyle(theme.hangUp)
                                .accessibilityLabel("Not secure")
                            host
                        }
                    }
                }
            }
            .font(Theme.siteHost)
        }
        .foregroundStyle(theme.ink)
        .lineLimit(1)
        .frame(maxWidth: .infinity, minHeight: Theme.site, alignment: .leading)
        .accessibilityElement(children: .contain)
        .overlay {
            // The button owns the first mouse-up. Keep the host and warning readable to VoiceOver.
            Button(action: edit) {
                Color.clear.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHidden(true)
        }
    }
}

#if DEBUG
    #Preview {
        VStack {
            SiteSummaryLine(title: "Winter in the tide pools", authority: "tidewater.example", secure: true) {}
            SiteSummaryLine(title: "bank.example", authority: "birds.example", secure: false) {}
        }
        .frame(width: Theme.sidebar)
    }
#endif
