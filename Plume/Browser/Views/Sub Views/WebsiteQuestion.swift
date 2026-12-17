import SwiftUI

/// An attributed website question or a browser warning about possible edits.
struct WebsiteQuestion: View {
    /// The verified origin and bounded content.
    let item: PageQuestion
    /// The receiver of the answer.
    let panels: PagePanels
    @State private var response = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if item.kind == .leave {
                Label("Leave this page?", systemImage: "square.and.pencil")
                    .font(.headline)
            } else {
                Label("Website message", systemImage: "bubble.left")
                    .font(.headline)
            }
            Text(verbatim: item.site).monospaced().fontWeight(.medium)
                .lineLimit(1).truncationMode(.head).help(Text(verbatim: item.site))
            if item.kind == .leave {
                Text("This page has a form or editor. Any unsent changes may be lost.")
            } else {
                Text(verbatim: item.message)
                    .lineLimit(4)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
            }
            if case .prompt(let suggested) = item.kind {
                TextField("Reply to website", text: $response)
                    .onAppear { response = suggested }
            }
            HStack {
                Spacer()
                if item.kind == .leave {
                    Button("Stay") { panels.finish(item, value: nil) }
                        .keyboardShortcut(.cancelAction)
                    Button("Leave page", role: .destructive) { panels.finish(item, value: "") }
                        .keyboardShortcut("l", modifiers: [.command, .shift])
                } else {
                    if item.kind != .alert {
                        Button("Cancel") { panels.finish(item, value: nil) }
                            .keyboardShortcut(.cancelAction)
                    }
                    Button("OK") { panels.finish(item, value: response) }
                        .keyboardShortcut("o", modifiers: [.command, .shift])
                }
            }
        }
        .padding(16)
        .frame(maxWidth: 420)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .padding(.horizontal)
        .padding(.bottom, 10)
    }
}

#if DEBUG
    #Preview("Question") {
        WebsiteQuestion(
            item: PageQuestion(site: "birds.example", kind: .confirm, message: "Continue?"), panels: PagePanels())
    }
    #Preview("Long") {
        WebsiteQuestion(
            item: PageQuestion(
                site: "birds.example", kind: .prompt(""), message: String(repeating: "Notes ", count: 100)),
            panels: PagePanels())
    }
    #Preview("Leave") {
        WebsiteQuestion(item: PageQuestion(site: "birds.example", kind: .leave, message: ""), panels: PagePanels())
    }
#endif
