import SwiftUI

/// An attributed website question or a browser warning about possible edits.
struct WebsiteQuestion: View {
    /// The verified origin and bounded content.
    let item: PageQuestion
    /// The receiver of the answer.
    let panels: PagePanels
    @Environment(\.plumeTheme) private var theme
    @FocusState private var refusing: Bool
    @State private var response = ""

    private var opensApp: Bool {
        if case .appLink = item.kind { true } else { false }
    }

    var body: some View {
        QuestionCard(
            width: item.kind == .leave ? Theme.question : Theme.message,
            readingSurface: item.kind == .leave ? theme.surface.opacity(0.72) : .clear
        ) {
            VStack(alignment: .leading, spacing: Theme.inset) {
                if item.kind == .leave {
                    QuestionHeading(
                        title: "Leave this page?", symbol: "square.and.pencil", site: item.site, compact: true)
                } else if item.kind == .generatedDownload {
                    QuestionHeading(
                        title: "Download this file?", symbol: "arrow.down.to.line", site: item.site, compact: true)
                } else if item.kind == .externalApp {
                    QuestionHeading(
                        title: "Return to app?", symbol: "app.badge.checkmark", site: item.site, compact: true)
                } else if case .appLink(let app) = item.kind {
                    QuestionHeading(
                        title: "Open “\(app)”?", symbol: "arrow.up.forward.app", site: item.site, compact: true)
                } else {
                    QuestionHeading(
                        title: "Website message", symbol: "text.bubble.fill", site: item.site, compact: true)
                }
                if item.kind == .leave {
                    Text("Leaving may discard changes you haven’t sent.")
                        .font(Theme.body.weight(.medium))
                } else if item.kind == .generatedDownload {
                    Text("Only save this file if you requested it. It won’t open automatically.")
                } else {
                    if item.kind == .externalApp {
                        Text("Continue only if you started signing in to this app.")
                            .font(Theme.body.weight(.medium))
                    } else if opensApp {
                        Text("Continue only if you expected to open this app.")
                            .font(Theme.body.weight(.medium))
                    }
                    let message = Text(verbatim: item.message)
                        .font(Theme.body.weight(item.kind == .externalApp || opensApp ? .semibold : .medium))
                        .foregroundStyle(theme.ink)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ViewThatFits(in: .vertical) {
                        message
                        ScrollView { message.accessibilityHidden(true) }
                            .scrollIndicators(.visible)
                            .frame(height: Theme.messageHeight)
                            .accessibilityLabel(Text(verbatim: item.message))
                            .accessibilityIdentifier("messageScroll")
                    }
                    .frame(maxHeight: Theme.messageHeight)
                    .clipped()
                }
                if case .prompt(let suggested) = item.kind {
                    TextField("Reply to website", text: $response)
                        .onAppear { response = suggested }
                }
                HStack(spacing: Theme.space) {
                    if item.kind == .leave {
                        Button("Stay") { panels.finish(item, value: nil) }
                            .keyboardShortcut(.cancelAction)
                            .focused($refusing)
                        Button("Leave page", role: .destructive) { panels.finish(item, value: "") }
                            .keyboardShortcut("l", modifiers: [.command, .shift])
                    } else if item.kind == .externalApp || item.kind == .generatedDownload || opensApp {
                        Button("Cancel") { panels.finish(item, value: nil) }
                            .keyboardShortcut(.cancelAction)
                            .focused($refusing)
                        if item.kind == .generatedDownload {
                            Button("Save") { panels.finish(item, value: "") }
                        } else if opensApp {
                            Button("Open") { panels.finish(item, value: "") }
                                .accessibilityIdentifier("openApp")
                        } else {
                            Button("Open app") { panels.finish(item, value: "") }
                        }
                    } else {
                        if item.kind != .alert {
                            Button("Cancel") { panels.finish(item, value: nil) }
                                .keyboardShortcut(.cancelAction)
                                .focused($refusing)
                        }
                        Button("OK") { panels.finish(item, value: response) }
                            .keyboardShortcut("o", modifiers: [.command, .shift])
                    }
                }
            }
            .defaultFocus($refusing, item.kind != .alert)
            .buttonStyle(.glass)
            .controlSize(.regular)
        }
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
    #Preview("Open app") {
        WebsiteQuestion(
            item: PageQuestion(
                site: "notes.example", kind: .appLink("Notes Example"), message: "com.example.notes · ABCDE12345"),
            panels: PagePanels())
    }
    #Preview("Leave") {
        WebsiteQuestion(item: PageQuestion(site: "birds.example", kind: .leave, message: ""), panels: PagePanels())
    }
#endif
