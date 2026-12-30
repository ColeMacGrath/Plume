import QuickLook
import SwiftUI

/// A finished file.
///
/// Plume checks that it is still the same one before it leaves the app.
struct FileRow: View {
    /// The saved file.
    let file: DownloadReceipt
    /// Why the file is not in the Files app.
    var setback: DownloadItem.Setback?
    /// Tries again to remove an incomplete file of an earlier attempt, absent when there is none.
    var cleanUp: (() async -> Void)?
    /// The file to show.
    @Binding var preview: URL?
    /// Starts the download again, where that is possible.
    let again: (() async -> Void)?
    /// Removes it.
    let remove: () async -> Void
    @State private var isMissing = false
    @State private var shared: SharedFile?

    private struct SharedFile: Identifiable {
        let id = UUID()
        let url: URL
    }

    var body: some View {
        Button {
            Task { await open() }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: file.canPreview ? "doc.richtext" : "doc").font(.title2).foregroundStyle(.tint).frame(
                    width: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: file.name).modifier(NameLines()).truncationMode(.middle)
                    Text(verbatim: file.site).font(.footnote).muted().lineLimit(1).truncationMode(
                        .head)
                    if file.runsCode {
                        Label(
                            "Can run code. Open it only if you trust this website.",
                            systemImage: "exclamationmark.triangle"
                        ).font(.footnote)
                    }
                    if let setback { Text(setback.words).font(.footnote) }
                    if cleanUp != nil { Text("Couldn’t remove the incomplete file.").font(.footnote) }
                    if isMissing { Text("File missing or no longer verified.").font(.footnote) }
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 52)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .swipeActions {
            Button("Remove from List", systemImage: "xmark") { Task { await remove() } }
        }
        .contextMenu {
            Button("Share", systemImage: "square.and.arrow.up") { Task { await share() } }
            if let cleanUp { Button("Remove Incomplete File", systemImage: "trash") { Task { await cleanUp() } } }
            if let again { Button("Download Again", systemImage: "arrow.clockwise") { Task { await again() } } }
            Button("Remove from List", systemImage: "xmark") { Task { await remove() } }
        }
        .sheet(item: $shared) { ShareSheet(url: $0.url).presentationDetents([.medium, .large]) }
    }

    private func open() async {
        // Only a checked PDF opens here. Everything else goes where the person sends it.
        guard file.canPreview else { return await share() }
        do { preview = try await file.verifiedPDF(); isMissing = false } catch { isMissing = true }
    }

    private func share() async {
        do { shared = SharedFile(url: try await file.verified()); isMissing = false } catch { isMissing = true }
    }
}
