import SwiftUI

/// A host that was reached without a secure connection, with a warning in front of it.
///
/// A whole host says more than the words, so a narrow card keeps the symbol instead.
struct OpenHost: View {
    /// The committed authority.
    let authority: String
    @Environment(\.plumeTheme) private var theme

    var body: some View {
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

    private var host: some View {
        // The end of a host decides who owns it.
        Text(verbatim: authority).truncationMode(.head)
    }
}

#if DEBUG
    #Preview {
        VStack(alignment: .leading) {
            OpenHost(authority: "192.168.0.1")
            OpenHost(authority: "a-very-long-name-for-a-small-nest.birds.example")
        }
        .lineLimit(1)
        .frame(width: Theme.sidebar)
    }
#endif
