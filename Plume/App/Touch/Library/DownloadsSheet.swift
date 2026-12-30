import QuickLook
import SwiftUI

/// The files of this space, or of private browsing.
struct DownloadsSheet: View {
    /// The list on screen.
    let model: DownloadsModel
    @State private var preview: URL?
    @State private var isClearing = false
    @Environment(\.dismiss) private var dismiss

    private var canClear: Bool { !model.previous.isEmpty || model.items.contains { $0.canRemove } }

    var body: some View {
        NavigationStack {
            List {
                if model.privateWindow {
                    Text("Closing private browsing stops unfinished downloads and clears this list. Saved files stay.")
                        .font(.footnote)
                        .muted()
                }
                if model.unavailable {
                    Label("Some completed files couldn’t be listed.", systemImage: "exclamationmark.triangle")
                }
                ForEach(model.items) { item in
                    if let file = item.receipt, !item.unfinished {
                        FileRow(
                            file: file, setback: item.setback,
                            cleanUp: item.canCleanUp ? { await item.cleanUp() } : nil, preview: $preview,
                            again: item.canDownloadAgain ? { await item.downloadAgain() } : nil
                        ) {
                            await model.remove(item)
                        }
                    } else {
                        TransferRow(item: item) { await model.remove(item) }
                    }
                }
                ForEach(model.previous) { file in
                    FileRow(file: file, preview: $preview, again: nil) { await model.remove(file) }
                }
            }
            .listStyle(.plain)
            .overlay {
                if model.items.isEmpty, model.previous.isEmpty {
                    SceneMessage("No downloads yet.", scene: .downloads)
                }
            }
            .navigationTitle(model.privateWindow ? "Private downloads" : "Downloads")
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done", systemImage: "xmark", role: .close) { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Clear finished") { isClearing = true }.disabled(isClearing || !canClear)
                }
            }
            .quickLookPreview($preview)
        }
        .task { await model.restore() }
        .task(id: isClearing) {
            guard isClearing else { return }
            await model.clear()
            isClearing = false
        }
    }
}

#if DEBUG
    #Preview("Files") {
        DownloadsSheet(model: .example())
    }
    #Preview("Empty") {
        DownloadsSheet(model: DownloadsModel())
    }
#endif
