import SwiftUI

/// A verified download offered to Finder or a drag destination, never launched here.
struct SavedDownload: View {
    /// The space’s completed file reference.
    let file: DownloadReceipt
    @Environment(\.plumeTheme) private var theme
    @State private var revealing = false
    @State private var missing = false

    var body: some View {
        HStack(spacing: Theme.space) {
            HStack(spacing: Theme.space) {
                Image(systemName: file.caution ? "exclamationmark.triangle" : "doc.fill")
                    .font(Theme.title).foregroundStyle(theme.accent).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Theme.compact) {
                    Text(verbatim: file.name).font(Theme.body.bold()).lineLimit(1).truncationMode(.middle)
                    Text(verbatim: file.site).font(.callout.monospaced()).lineLimit(1).truncationMode(.head)
                    if file.caution { Text("Program, script or unknown format").bold() }
                    if missing { Text("File missing or no longer verified.") }
                }
            }
            .draggable(file)
            Spacer()
            Button("Show in Finder", systemImage: "folder") { revealing = true }
                .disabled(revealing)
                .buttonStyle(.glass)
        }
        .task(id: revealing) {
            guard revealing else { return }
            defer { revealing = false }
            do {
                let url = try await file.verified()
                guard !Task.isCancelled else { return }
                missing = false
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } catch { missing = true }
        }
    }
}

#if DEBUG
    #Preview {
        if let example = DownloadsModel.example().previous.first { SavedDownload(file: example) }
    }
#endif
