import SwiftUI

/// A transfer’s originating authority, speed and available actions.
struct DownloadRow: View {
    /// An active or recently finished transfer.
    let item: DownloadItem
    @Environment(\.plumeTheme) private var theme
    @State private var operation: Operation?

    private enum Operation { case pause, resume, retry }

    var body: some View {
        HStack(spacing: Theme.space) {
            if let file = item.receipt, !item.unfinished {
                SavedDownload(file: file)
            } else {
                Image(systemName: "arrow.down.doc")
                    .font(Theme.title)
                    .frame(width: Theme.row, height: Theme.row)
                    .background(theme.field, in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Theme.compact) {
                    if let name = item.name { Text(verbatim: name).font(Theme.body.bold()).lineLimit(1) }
                    Text(verbatim: item.site).font(.callout.monospaced()).lineLimit(1).truncationMode(.head)
                    if let rate = item.bytesPerSecond {
                        Text("\(rate.formatted(.byteCount(style: .file)))/s")
                            .font(Theme.body.monospacedDigit().weight(.semibold))
                            .foregroundStyle(theme.ink)
                            .accessibilityIdentifier("downloadSpeed")
                    }
                    if item.cleanupFailed { Text("Couldn’t remove the incomplete file.") }
                    if let value = item.progress, item.phase == .running {
                        ProgressView(value: value).accessibilityLabel("Download progress")
                            .frame(maxWidth: Theme.commandHost)
                    }
                }
                Spacer()
            }
            switch item.phase {
            case .running:
                if item.supportsRestart { Button("Pause") { operation = .pause } }
            case .pausing: Text("Pausing…")
            case .restarting: Text("Restarting…")
            case .checking: Text("Checking file")
            case .cancelling: Text("Cancelling…")
            case .cancelled: EmptyView()
            case .paused, .failed:
                if item.phase == .failed { Text("Failed") } else { Text("Paused") }
                if item.supportsRestart {
                    if item.canResume { Button("Resume") { operation = .resume } }
                    Button("Retry") { operation = .retry }
                }
            case .previewFailed: Text("Preview unavailable")
            case .saved: EmptyView()
            }
            if item.canCancel {
                Button("Cancel download", systemImage: "xmark", role: .destructive) {
                    Task { await item.cancel() }
                }
                .labelStyle(.iconOnly)
                .help("Cancel download and delete the partial file")
            }
        }
        .padding(Theme.inset)
        .background(theme.field.opacity(0.55), in: RoundedRectangle(cornerRadius: Theme.group))
        .buttonStyle(.glass)
        .disabled(operation != nil)
        .task(id: operation) {
            guard let operation else { return }
            switch operation {
            case .pause: await item.pause()
            case .resume: await item.resume()
            case .retry: await item.retry()
            }
            self.operation = nil
        }
    }
}

#if DEBUG
    #Preview {
        if let first = DownloadsModel.example().items.first { DownloadRow(item: first) }
    }
#endif
