import SwiftUI

/// Shows the committed site even while the user edits another address.
struct SiteIdentity: View {
    /// WebKit's last committed location and transport state.
    let location: PageLocation

    var body: some View {
        HStack {
            switch location {
            case .empty:
                Text("Opening page…", comment: "No document has committed.")
            case .local:
                Text("Offline article", comment: "The built-in page has no website address.")
            case .web(let address, let secure):
                if !secure {
                    Label("Not secure", systemImage: "exclamationmark.triangle")
                        .fixedSize()
                }
                Text(verbatim: address.authority)
                    .fontWeight(.semibold)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .help(Text(verbatim: address.url.absoluteString))
            }
        }
        .font(Theme.body)
    }
}

#if DEBUG
    #Preview { SiteIdentity(location: .local) }
    #Preview("Opening") { SiteIdentity(location: .empty) }
    #Preview("Secure") { SiteIdentity(location: FakePage.website().navigation.location) }
    #Preview("Warning") { SiteIdentity(location: FakePage.website(secure: false).navigation.location) }
    #Preview("Long host") { SiteIdentity(location: FakePage.website(secure: false, long: true).navigation.location) }
#endif
