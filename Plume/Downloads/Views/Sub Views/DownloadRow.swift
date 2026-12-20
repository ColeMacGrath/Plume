import SwiftUI

/// A transfer’s originating authority, speed and available actions.
struct DownloadRow: View {
    /// An active or recently finished transfer.
    let item: DownloadItem
    /// Removes the entry from its owning list.
    let remove: () async -> Void
    @Environment(\.plumeTheme) private var theme
    @State private var operating = false

    var body: some View {
        Group {
            if let file = item.receipt, !item.unfinished {
                SavedDownload(
                    file: file,
                    status: status,
                    downloadAgainFailed: item.downloadAgainFailed,
                    downloadAgain: item.canDownloadAgain ? { await item.downloadAgain() } : nil,
                    remove: item.canRemove ? remove : nil
                )
            } else {
                HStack(spacing: Theme.space) {
                    Image(systemName: "arrow.down.doc")
                        .font(Theme.title)
                        .frame(width: Theme.row, height: Theme.row)
                        .background(theme.field, in: Circle())
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: Theme.compact) {
                        if let name = item.name {
                            Text(verbatim: name).font(Theme.body.bold()).lineLimit(1).truncationMode(.middle)
                        }
                        Text(verbatim: item.site)
                            .font(Theme.host)
                            .foregroundStyle(theme.ink)
                            .lineLimit(1).truncationMode(.head)
                        if let status { Text(status).foregroundStyle(theme.muted) }
                        if let rate = item.bytesPerSecond {
                            Text("\(rate.formatted(.byteCount(style: .file)))/s")
                                .font(Theme.body.monospacedDigit().weight(.semibold))
                                .foregroundStyle(theme.ink)
                                .accessibilityIdentifier("downloadSpeed")
                        }
                        if item.cleanupFailed { Text("Couldn’t remove the incomplete file.") }
                        if item.downloadAgainFailed { Text("Couldn’t start another download.") }
                        if let value = item.progress, item.phase == .running {
                            ProgressView(value: value).accessibilityLabel("Download progress")
                                .frame(maxWidth: Theme.commandHost)
                        }
                    }
                    Spacer(minLength: 0)
                    actions
                }
            }
        }
        .padding(Theme.inset)
        .background(theme.field.opacity(0.55), in: RoundedRectangle(cornerRadius: Theme.group))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("downloadRow")
    }

    private var status: LocalizedStringKey? {
        switch item.phase {
        case .running, .saved: nil
        case .pausing: "Pausing…"
        case .restarting: "Restarting…"
        case .checking: "Checking file"
        case .cancelling: "Cancelling…"
        case .cancelled: "Cancelled"
        case .paused: "Paused"
        case .failed: "Failed"
        case .previewFailed: "Preview unavailable"
        }
    }

    private var actions: some View {
        HStack(spacing: Theme.compact) {
            if item.phase == .running, item.supportsPause {
                action("Pause", symbol: "pause.fill") { await item.pause() }
            }
            if item.phase == .paused || item.phase == .failed {
                if item.canResume {
                    action("Resume", symbol: "play.fill") { await item.resume() }
                }
                if item.supportsRestart, !item.canDownloadAgain {
                    action("Retry", symbol: "arrow.clockwise") { await item.retry() }
                }
            }
            if item.canDownloadAgain {
                action("Download Again", symbol: "arrow.clockwise") { await item.downloadAgain() }
            }
            if item.canCancel {
                action("Cancel download", symbol: "stop.fill", help: "Cancel download and delete the partial file") {
                    await item.cancel()
                }
            }
            if item.canRemove, !item.canCancel {
                action("Remove from List", symbol: "xmark") { await remove() }
            }
        }
        .buttonStyle(.borderless)
        .labelStyle(.iconOnly)
        .foregroundStyle(theme.ink)
        .disabled(operating)
        .fixedSize(horizontal: true, vertical: false)
    }

    private func action(
        _ label: LocalizedStringKey, symbol: String, help: LocalizedStringKey? = nil,
        perform: @escaping () async -> Void
    ) -> some View {
        Button {
            guard !operating else { return }
            operating = true
            Task {
                await perform()
                operating = false
            }
        } label: {
            Label(label, systemImage: symbol)
                .frame(width: Theme.row, height: Theme.row)
                .contentShape(Rectangle())
        }
        .help(Text(help ?? label))
    }
}

#if DEBUG
    #Preview {
        if let first = DownloadsModel.example().items.first { DownloadRow(item: first, remove: {}) }
    }
#endif
