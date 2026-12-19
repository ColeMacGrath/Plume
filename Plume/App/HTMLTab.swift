import SwiftUI
import UniformTypeIdentifiers

/// Presents one file across the ordinary tab viewport, separate from website accounts.
struct HTMLTab: View {
    /// The document retained by the tab list.
    @Bindable var page: LocalHTMLPage

    var body: some View {
        VStack(spacing: 0) {
            if page.wrongFolder {
                Text("Choose the folder that contains this HTML file.").padding(Theme.gap)
            }
            if page.failed {
                ContentUnavailableView("Couldn’t open this HTML file", systemImage: "doc.badge.ellipsis")
            } else if let content = page.content {
                LocalHTMLView(content: content).id(ObjectIdentifier(content))
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { page.display() }
        .onDisappear { page.hide() }
        .fileImporter(isPresented: $page.choosing, allowedContentTypes: [.folder], allowsMultipleSelection: false) {
            result in
            if let choice = try? result.get().first { page.load(folder: choice) }
        }
    }
}
