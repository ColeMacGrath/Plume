import QuickLook
import SwiftUI

/// A file that is still on its way, or stopped.
struct TransferRow: View {
    /// The download.
    let item: DownloadItem
    /// Removes it.
    let remove: () async -> Void
    @State private var isBusy = false

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: item.name ?? item.site).modifier(NameLines()).truncationMode(.middle)
                HStack(spacing: 6) {
                    if item.name != nil { Text(verbatim: item.site).lineLimit(1).truncationMode(.head) }
                    if let status = item.phase.status { Text(status) }
                    if let rate = item.bytesPerSecond {
                        Text("\(rate.formatted(.byteCount(style: .file)))/s").monospacedDigit()
                    }
                }
                .font(.footnote)
                .muted()
                if item.cleanupFailed { Text("Couldn’t remove the incomplete file.").font(.footnote) }
                if item.downloadAgainFailed { Text("Couldn’t start another download.").font(.footnote) }
                if let value = item.progress, item.phase == .running {
                    ProgressView(value: value).accessibilityLabel("Download progress")
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                if item.phase == .running, item.supportsPause { button("Pause", "pause.fill") { await item.pause() } }
                if item.phase == .paused || item.phase == .failed {
                    if item.canResume { button("Resume", "play.fill") { await item.resume() } }
                    if item.supportsRestart, !item.canDownloadAgain {
                        button("Retry", "arrow.clockwise") { await item.retry() }
                    }
                }
                if item.canDownloadAgain { button("Download Again", "arrow.clockwise") { await item.downloadAgain() } }
                if item.canCancel {
                    button("Cancel download", "xmark") { await item.cancel() }
                } else if item.canRemove {
                    button("Remove from List", "xmark") { await remove() }
                }
            }
            .disabled(isBusy)
        }
        .frame(minHeight: 52)
    }

    private func button(_ title: LocalizedStringKey, _ symbol: String, perform: @escaping () async -> Void) -> some View
    {
        Button(title, systemImage: symbol) {
            guard !isBusy else { return }
            isBusy = true
            Task {
                await perform()
                isBusy = false
            }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .frame(width: 44, height: 44)
    }
}

#if DEBUG
    #Preview {
        List {
            ForEach(DownloadsModel.example().items) { TransferRow(item: $0, remove: {}) }
        }
    }
#endif
