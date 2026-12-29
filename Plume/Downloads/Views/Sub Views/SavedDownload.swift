import SwiftUI

/// A verified download offered to Finder, a drag destination or Preview for eligible PDFs.
struct SavedDownload: View {
    /// The space’s completed file reference.
    let file: DownloadReceipt
    /// An optional preview error associated with this completed transfer.
    var status: LocalizedStringKey?
    /// Why the file is not where the person wanted it.
    var setback: DownloadItem.Setback?
    /// Tries again to remove an incomplete file of an earlier attempt, absent when there is none.
    var cleanUp: (() async -> Void)?
    /// Whether starting another download failed.
    var downloadAgainFailed = false
    /// Starts another transfer if the originating transport is available.
    var downloadAgain: (() async -> Void)?
    /// Forgets the reference without deleting the saved file.
    var remove: (() async -> Void)?
    @Environment(\.plumeTheme) private var theme
    @State private var operating = false
    @State private var revealing = false
    @State private var missing = false

    var body: some View {
        HStack(spacing: Theme.space) {
            HStack(spacing: Theme.space) {
                Image(systemName: "doc.fill")
                    .font(Theme.title)
                    .frame(width: Theme.row, height: Theme.row)
                    .foregroundStyle(theme.accent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Theme.compact) {
                    Text(verbatim: file.name).font(Theme.body.bold()).lineLimit(1).truncationMode(.middle)
                    Text(verbatim: file.site).font(.callout.monospaced()).lineLimit(1).truncationMode(.head)
                    if file.runsCode {
                        Label(
                            "Can run code. Open it only if you trust this website.",
                            systemImage: "exclamationmark.triangle"
                        )
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("downloadCaution")
                    }
                    if let status { Text(status).foregroundStyle(theme.muted) }
                    if let setback { Text(setback.words).fixedSize(horizontal: false, vertical: true) }
                    if cleanUp != nil { Text("Couldn’t remove the incomplete file.") }
                    if missing { Text("File missing or no longer verified.") }
                    if downloadAgainFailed { Text("Couldn’t start another download.") }
                }
            }
            .draggable(file)
            Spacer(minLength: 0)
            HStack(spacing: Theme.compact) {
                Button {
                    revealing = true
                } label: {
                    Label("Show in Finder", systemImage: "magnifyingglass")
                        .frame(width: Theme.row, height: Theme.row)
                        .contentShape(Rectangle())
                }
                .help("Show in Finder")
                if case .displaced(let original) = setback {
                    action("Show Earlier File in Finder", symbol: "clock.arrow.circlepath") {
                        NSWorkspace.shared.activateFileViewerSelecting([original])
                    }
                }
                if let cleanUp {
                    action("Remove Incomplete File", symbol: "trash") { await cleanUp() }
                }
                if file.canPreview {
                    action("Open in Preview", symbol: "doc.richtext") {
                        do {
                            let url = try await file.verifiedPDF()
                            guard !Task.isCancelled else { return }
                            try await DownloadFiles.preview(url)
                            missing = false
                        } catch { missing = true }
                    }
                }
                if let downloadAgain {
                    action("Download Again", symbol: "arrow.clockwise") { await downloadAgain() }
                }
                if let remove {
                    action("Remove from List", symbol: "xmark") { await remove() }
                }
            }
            .buttonStyle(.borderless)
            .labelStyle(.iconOnly)
            .foregroundStyle(theme.ink)
            .disabled(operating || revealing)
            .fixedSize(horizontal: true, vertical: false)
        }
        .task(id: revealing) {
            guard revealing else { return }
            defer { revealing = false }
            await reveal()
        }
    }

    private func reveal() async {
        do {
            let url = try await file.verified()
            guard !Task.isCancelled else { return }
            missing = false
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch { missing = true }
    }

    private func action(
        _ label: LocalizedStringKey, symbol: String, perform: @escaping () async -> Void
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
        .help(Text(label))
    }
}

#if DEBUG
    #Preview {
        if let example = DownloadsModel.example().previous.first { SavedDownload(file: example, remove: {}) }
    }
#endif
