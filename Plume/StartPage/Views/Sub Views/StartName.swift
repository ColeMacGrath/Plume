import SwiftUI

/// The name of the space below the date, while no sidebar shows it.
struct StartName: View {
    /// The name.
    let name: String

    var body: some View {
        Text(verbatim: name)
            .font(Theme.siteHost)
            .lineLimit(1)
            .truncationMode(.tail)
            .transition(.opacity)
    }
}
