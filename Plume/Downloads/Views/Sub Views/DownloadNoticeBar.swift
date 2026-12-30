import SwiftUI

/// The bar of the notice, apart from its words so they don’t redraw with it.
struct DownloadNoticeBar: View {
    /// The files it measures.
    let ticket: DownloadTicket
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        ProgressView(value: ticket.progress).progressViewStyle(.linear).controlSize(.small).tint(theme.accent)
            .accessibilityLabel("Download progress")
    }
}
