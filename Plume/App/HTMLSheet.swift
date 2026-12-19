import SwiftUI
import UniformTypeIdentifiers

/// Presents one local file separately from ordinary tabs and website accounts.
struct HTMLSheet: View {
    /// The file supplied by macOS.
    let file: LocalHTML
    /// Opens a checked web link through the ordinary incoming link policy.
    let open: (URL) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var choosing = false
    @State private var folder: URL?
    @State private var scope: URL?
    @State private var failed = false
    @State private var wrongFolder = false
    @State private var accessingFile = false
    @State private var accessingFolder = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Theme.space) {
                Label("Local HTML", systemImage: "doc.richtext").font(.headline)
                Text(verbatim: file.url.lastPathComponent)
                    .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                Spacer()
                if folder == nil {
                    Button("Choose asset folder…") { choosing = true }
                } else {
                    Button("Disconnect folder") { disconnect() }
                }
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .buttonStyle(.glass)
            .padding(Theme.inset)
            if wrongFolder {
                Text("Choose the folder that contains this HTML file.").padding(.bottom, Theme.gap)
            }
            Divider()
            if failed {
                ContentUnavailableView("Couldn’t open this HTML file", systemImage: "doc.badge.ellipsis")
            } else if let scope {
                LocalHTMLView(file: file, scope: scope, failed: { failed = true }) { url in
                    dismiss()
                    open(url)
                }.id(scope)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: Theme.minimum.width, idealWidth: 1024, minHeight: Theme.minimum.height, idealHeight: 680)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder], allowsMultipleSelection: false) {
            result in
            guard let choice = try? result.get().first else { return }
            accessingFolder = choice.startAccessingSecurityScopedResource()
            folder = choice
        }
        .task(id: folder) {
            if !accessingFile { accessingFile = file.url.startAccessingSecurityScopedResource() }
            let checked = await file.scope(folder: folder)
            guard !Task.isCancelled else { return }
            if checked == nil && folder != nil {
                wrongFolder = true
                disconnect()
                return
            }
            if folder != nil { wrongFolder = false }
            failed = checked == nil
            scope = checked
        }
        .onDisappear {
            if accessingFile { file.url.stopAccessingSecurityScopedResource() }
            if accessingFolder { folder?.stopAccessingSecurityScopedResource() }
        }
    }

    private func disconnect() {
        scope = nil
        if accessingFolder { folder?.stopAccessingSecurityScopedResource() }
        accessingFolder = false
        folder = nil
    }
}
