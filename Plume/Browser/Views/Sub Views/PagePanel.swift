import SwiftUI

/// Native controls for a single website request above the requesting document.
struct PagePanel: View {
    /// The page owning this presentation.
    let page: PageNavigation
    /// The window action for a confirmed destination.
    let open: (WebAddress) -> Void

    @FocusState private var dismissing: Bool

    var body: some View {
        let panels = page.panels
        if let question = panels.question {
            WebsiteQuestion(item: question, panels: panels)
                .id(question.id)
        } else if let item = panels.popup {
            QuestionCard(width: Theme.message) {
                VStack(alignment: .leading, spacing: Theme.space) {
                    QuestionHeading(
                        title: "New tab requested by", symbol: "square.on.square", site: item.site, compact: true)
                    Text(verbatim: item.destination.authority)
                        .lineLimit(1).truncationMode(.head)
                        .monospaced()
                        .help(Text(verbatim: item.destination.url.absoluteString))
                    HStack(spacing: Theme.gap) {
                        Button("Dismiss") { panels.dismissPopup() }
                            .keyboardShortcut(.cancelAction)
                            .focused($dismissing)
                        if panels.permittedSite == item.site {
                            Button("Block this site’s pop-ups") { panels.permit(nil) }
                            Button("Open tab") {
                                if let destination = panels.take(item, on: page) { open(destination) }
                            }
                        } else {
                            Button("Allow pop-ups in this tab") { panels.permit(item.site) }
                        }
                    }
                }
                .defaultFocus($dismissing, true)
                .buttonStyle(.glass)
                .controlSize(.regular)
            }
        } else if let site = page.secureSite, panels.permittedSite == site {
            Button("Block this site’s pop-ups") { panels.permit(nil) }.buttonStyle(.glass).padding(.bottom, Theme.gap)
        }
    }
}

#if DEBUG
    #Preview("Empty") { PagePanel(page: PageNavigation()) { _ in } }
    #Preview("Blocked") {
        let page = FakePage.website().navigation
        let _ = page.panels.offer(from: "birds.example", url: URL(string: "https://notes.example"))
        PagePanel(page: page) { _ in }
    }
#endif
