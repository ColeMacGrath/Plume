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
    @State private var name = ""
    @State private var password = ""

    private var opensApp: Bool {
        if case .appLink = item.kind { true } else { false }
    }

    /// Whether a file can be saved for this site from now on, or nil for any other question.
    private var remembers: Bool? {
        if case .generatedDownload(let remembers) = item.kind { remembers } else { nil }
    }

    /// Whether an earlier answer was refused, or nil for any other question.
    private var retrying: Bool? {
        if case .signIn(let retry) = item.kind { retry } else { nil }
    }

    /// The fields a login card shows, or nil for any other question.
    private var filling: (name: Bool, password: Bool)? {
        #if os(macOS)
            if case .fill(let name, let password) = item.kind { return (name, password) }
        #endif
        return nil
    }

    var body: some View {
        #if os(macOS)
            if case .passkey(let prompt) = item.kind {
                PasskeyQuestion(item: item, prompt: prompt, panels: panels)
            } else if case .work(let request) = item.kind {
                WorkQuestion(item: item, request: request, panels: panels)
            } else {
                question
            }
        #else
            question
        #endif
    }

    private var question: some View {
        QuestionCard(width: item.kind == .leave ? Theme.question : Theme.message) {
            VStack(alignment: .leading, spacing: Theme.inset) {
                if item.kind == .leave {
                    QuestionHeading(
                        title: "Leave this page?", symbol: "square.and.pencil", site: item.site, compact: true)
                } else if retrying != nil {
                    QuestionHeading(title: "Sign in", symbol: "key.fill", site: item.site, compact: true)
                } else if filling != nil {
                    QuestionHeading(title: "Fill in your login", symbol: "key.fill", site: item.site, compact: true)
                } else if remembers != nil {
                    QuestionHeading(
                        title: "Download this file?", symbol: "arrow.down.to.line", site: item.site, compact: true)
                } else if item.kind == .externalApp {
                    QuestionHeading(
                        title: "Return to app?", symbol: "app.badge.checkmark", site: item.site, compact: true)
                } else if item.kind == .localApp {
                    QuestionHeading(
                        title: "Finish signing in to an app?", symbol: "app.badge.checkmark", site: item.site,
                        compact: true)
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
                } else if let retrying {
                    Text(
                        retrying
                            ? "That name or password didn’t work. Try again."
                            : "This site needs a name and password. Plume doesn’t save them."
                    )
                    .font(Theme.body.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                    SignInFields(name: $name, password: $password)
                } else if let filling {
                    Text("Click a field and choose Passwords to use a login from Apple Passwords.")
                        .font(Theme.body.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                    SignInFields(
                        name: $name, password: $password, asksName: filling.name, asksPassword: filling.password)
                } else if remembers != nil {
                    Text("Only save this file if you requested it. It won’t open automatically.")
                } else {
                    if item.kind == .localApp {
                        Text("An app on this Mac waits for the answer here. Continue only if you started signing in.")
                            .font(Theme.body.weight(.medium))
                            .fixedSize(horizontal: false, vertical: true)
                    } else if item.kind == .externalApp {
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
                if let remembers {
                    // A phone, a longer language or larger text needs a second line.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: Theme.space) { saving(remembers) }
                        VStack(alignment: .leading, spacing: Theme.space) { saving(remembers) }
                    }
                } else {
                    answers
                }
            }
            .defaultFocus($refusing, item.kind != .alert && retrying == nil && filling == nil)
            .buttonStyle(.glass)
            .controlSize(Theme.answerControl)
        }
    }

    /// Refuses the file first, then the ways to save it.
    @ViewBuilder private func saving(_ remembers: Bool) -> some View {
        Button("Cancel") { panels.finish(item, value: nil) }
            .keyboardShortcut(.cancelAction)
            .focused($refusing)
        SaveChoices(remembers: remembers) { always in
            panels.finish(item, value: always ? PageQuestion.always : "")
        }
    }

    private var answers: some View {
        QuestionActions(spacing: Theme.space) {
            if item.kind == .leave {
                Button("Stay") { panels.finish(item, value: nil) }
                    .keyboardShortcut(.cancelAction)
                    .focused($refusing)
                Button("Leave page", role: .destructive) { panels.finish(item, value: "") }
                    .keyboardShortcut("l", modifiers: [.command, .shift])
                    .agrees()
            } else if retrying != nil {
                Button("Cancel") { panels.finish(item, value: nil) }
                    .keyboardShortcut(.cancelAction)
                // HTTP separates the two with a colon, so a name can't contain one.
                Button("Sign in") { panels.finish(item, value: "\(name):\(password)") }
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.isEmpty || name.contains(":"))
                    .agrees()
            } else if filling != nil {
                Button("Cancel") { panels.finish(item, value: nil) }
                    .keyboardShortcut(.cancelAction)
                Button("Fill") { panels.finish(item, value: name + "\n" + password) }
                    .keyboardShortcut(.defaultAction)
                    // A line break separates the two on their way to the page.
                    .disabled(
                        name.isEmpty && password.isEmpty || (name + password).contains(where: \.isNewline)
                    )
                    .agrees()
            } else if item.kind == .localApp {
                Button("Cancel") { panels.finish(item, value: nil) }
                    .keyboardShortcut(.cancelAction)
                    .focused($refusing)
                Button("Continue") { panels.finish(item, value: "") }.agrees()
            } else if item.kind == .externalApp || opensApp {
                Button("Cancel") { panels.finish(item, value: nil) }
                    .keyboardShortcut(.cancelAction)
                    .focused($refusing)
                Button("Open app") { panels.finish(item, value: "") }
                    .agrees()
                    .accessibilityIdentifier("openApp")
            } else {
                if item.kind != .alert {
                    Button("Cancel") { panels.finish(item, value: nil) }
                        .keyboardShortcut(.cancelAction)
                        .focused($refusing)
                }
                // Closing a plain message agrees to nothing, so it doesn’t wait.
                let close = Button("OK") { panels.finish(item, value: response) }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
                if item.kind == .alert { close } else { close.agrees() }
            }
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
    #Preview("Download") {
        WebsiteQuestion(
            item: PageQuestion(site: "birds.example", kind: .generatedDownload(remembers: true), message: ""),
            panels: PagePanels())
    }
    #Preview("Open app") {
        WebsiteQuestion(
            item: PageQuestion(
                site: "notes.example", kind: .appLink("Notes Example"), message: "com.example.notes · ABCDE12345"),
            panels: PagePanels())
    }
    #Preview("Local app") {
        WebsiteQuestion(
            item: PageQuestion(site: "auth.example", kind: .localApp, message: "localhost:54545"), panels: PagePanels())
    }
    #Preview("Sign in") {
        WebsiteQuestion(
            item: PageQuestion(site: "archive.example", kind: .signIn(retry: false), message: ""),
            panels: PagePanels())
    }
    #if os(macOS)
        #Preview("Fill") {
            WebsiteQuestion(
                item: PageQuestion(site: "birds.example", kind: .fill(name: true, password: true), message: ""),
                panels: PagePanels())
        }
    #endif
    #Preview("Leave") {
        WebsiteQuestion(item: PageQuestion(site: "birds.example", kind: .leave, message: ""), panels: PagePanels())
    }
#endif
