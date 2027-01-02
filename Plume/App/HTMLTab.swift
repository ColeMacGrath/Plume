import SwiftUI
import UniformTypeIdentifiers

/// Presents one file across the ordinary tab viewport, separate from website accounts.
struct HTMLTab: View {
    /// The document retained by the tab list.
    @Bindable var page: LocalHTMLPage
    #if os(iOS)
        @State private var shielding = false
    #endif

    var body: some View {
        VStack(spacing: 0) {
            if page.wrongFolder {
                Text("Choose the folder that contains this HTML file.").padding(Theme.gap)
            }
            if page.failed {
                ScenePage(scene: .file, title: "Couldn’t open this HTML file") { EmptyView() }
            } else if let content = page.content {
                #if os(iOS)
                    LocalHTMLView(content: content, shielded: page.reviewing || shielding)
                        .id(ObjectIdentifier(content))
                #else
                    LocalHTMLView(content: content).id(ObjectIdentifier(content))
                #endif
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { page.display() }
        .onDisappear { page.hide() }
        #if os(macOS)
            .sheet(isPresented: $page.reviewing) {
                HTMLChoices(page: page)
                .padding(Theme.outer)
                .frame(width: Theme.commandHeight)
                .delaysAnswers()
            }
        #else
            .task(id: page.reviewing) {
                // Keep a second tap intended for the closing question away from the document.
                if page.reviewing {
                    shielding = true
                } else if shielding {
                    do { try await Task.sleep(for: Theme.shieldDelay) } catch { return }
                    if !Task.isCancelled { shielding = false }
                }
            }
        #endif
        .fileImporter(isPresented: $page.choosing, allowedContentTypes: [.folder], allowsMultipleSelection: false) {
            result in
            if let choice = try? result.get().first {
                page.restrict()
                page.load(folder: choice)
                page.reviewing = true
            }
        }
    }
}
