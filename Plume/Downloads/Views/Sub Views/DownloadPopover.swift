import SwiftUI

/// The current space’s recent downloads, presented from the sidebar button.
struct DownloadPopover: View {
    /// The same list used by the full downloads window or private sheet.
    let model: DownloadsModel
    /// Opens the complete list in its existing presentation.
    let showAll: () -> Void
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        let recent = model.recentItems
        let running = model.items.filter { $0.phase == .running }
        let progress = running.reduce(0.0) { $0 + ($1.progress ?? 0) } / Double(max(1, running.count))
        VStack(alignment: .leading, spacing: Theme.space) {
            HStack(spacing: Theme.space) {
                Group {
                    if model.privateWindow {
                        Label("Private downloads", systemImage: "theatermasks.fill")
                    } else {
                        Label("Downloads", systemImage: "arrow.down.to.line")
                    }
                }
                .font(Theme.title)
                Spacer(minLength: Theme.gap)
                Button("Show all downloads", action: showAll)
                    .buttonStyle(.glass)
                    .controlSize(.small)
                    .fixedSize()
            }
            if !running.isEmpty {
                ProgressView(value: progress).accessibilityLabel("Download progress")
            }
            if model.unavailable {
                Label("Some completed files couldn’t be listed.", systemImage: "exclamationmark.triangle")
            }
            if model.items.isEmpty && model.previous.isEmpty {
                Text("No downloads yet.").foregroundStyle(theme.muted)
            } else {
                ScrollView {
                    VStack(spacing: Theme.gap) {
                        ForEach(recent) { item in DownloadRow(item: item) { await model.remove(item) } }
                        ForEach(model.previous.prefix(5 - recent.count)) { receipt in
                            SavedDownload(file: receipt, remove: { await model.remove(receipt) })
                                .padding(Theme.inset)
                                .background(theme.field.opacity(0.55), in: RoundedRectangle(cornerRadius: Theme.group))
                                .accessibilityElement(children: .contain)
                                .accessibilityIdentifier("downloadRow")
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: Theme.recovery)
            }
        }
        .padding(Theme.margin)
        .frame(width: Theme.recoveryWidth)
        .foregroundStyle(theme.ink)
        .task { await model.restore() }
    }
}
