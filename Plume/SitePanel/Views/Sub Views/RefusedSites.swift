import SwiftUI

/// The sites whose logins are never saved.
///
/// A view of its own, so a password on screen or a word in the search field doesn’t sort a long list again.
struct RefusedSites: View {
    /// The sites, in no order.
    let sites: Set<String>
    /// Lets Plume offer to save on a site again.
    let allow: (String) -> Void
    @Environment(\.plumeTheme) private var theme
    @State private var sorted: [String] = []

    var body: some View {
        LazyVStack(alignment: .leading, spacing: Theme.gap) {
            ForEach(sorted, id: \.self) { site in
                Divider()
                HStack {
                    Text(verbatim: site).font(Theme.host)
                    Text("Never saved").foregroundStyle(theme.muted)
                    Spacer()
                    Button("Allow") { allow(site) }
                        .accessibilityHint(Text(verbatim: site))
                }
            }
        }
        .onChange(of: sites, initial: true) { sorted = sites.sorted() }
    }
}

#if DEBUG
    #Preview("Refused sites") {
        RefusedSites(sites: ["birds.example", "nests.example"]) { _ in }
            .padding()
            .frame(width: 420)
    }
#endif
