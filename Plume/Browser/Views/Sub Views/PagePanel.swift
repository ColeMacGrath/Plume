import SwiftUI

/// Native controls for a single website request below the verified address.
struct PagePanel: View {
    /// The page owning this presentation.
    let page: PageNavigation
    /// The window action for a confirmed destination.
    let open: (WebAddress) -> Void

    var body: some View {
        let panels = page.panels
        if let question = panels.question {
            WebsiteQuestion(item: question, panels: panels)
                .id(question.id)
        } else if let item = panels.popup {
            VStack(spacing: 8) {
                Text("New tab requested by", comment: "The site appears on the next line.")
                    .font(.headline)
                Text(verbatim: item.site)
                    .lineLimit(1).truncationMode(.head).help(Text(verbatim: item.site))
                Text(verbatim: item.destination.authority)
                    .lineLimit(1).truncationMode(.head)
                    .monospaced()
                    .help(Text(verbatim: item.destination.url.absoluteString))
                HStack {
                    Button("Dismiss") { panels.dismissPopup() }
                        .keyboardShortcut(.cancelAction)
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
            .padding()
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            .padding(.bottom, 8)
        } else if let site = page.secureSite, panels.permittedSite == site {
            Button("Block this site’s pop-ups") { panels.permit(nil) }.padding(.bottom, 8)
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
