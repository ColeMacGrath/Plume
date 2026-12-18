import SwiftUI

/// A compact, read-only list of transfers in the current space.
struct DownloadsView: View {
    /// The list belonging to this space.
    let model: DownloadsModel
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            Label("Downloads", systemImage: "arrow.down.to.line.circle.fill")
                .font(Theme.title)
            if model.items.isEmpty {
                Text("No downloads yet.")
            } else {
                ScrollView {
                    LazyVStack(spacing: Theme.gap) {
                        ForEach(model.items) { item in
                            HStack {
                                Text(verbatim: item.site).lineLimit(1).truncationMode(.head)
                                Spacer()
                                Text(status(item.phase)).layoutPriority(1)
                            }
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: Theme.picker)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.space)
        .foregroundStyle(theme.ink)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: Theme.indent))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Downloads")
    }

    private func status(_ phase: DownloadItem.Phase) -> LocalizedStringResource {
        switch phase {
        case .running, .restarting: "Downloading"
        case .pausing, .paused: "Paused"
        case .checking: "Checking file"
        case .saved: "Saved"
        case .previewFailed: "Preview unavailable"
        case .failed: "Failed"
        }
    }
}

#if DEBUG
    #Preview { DownloadsView(model: DownloadsModel()) }
#endif
