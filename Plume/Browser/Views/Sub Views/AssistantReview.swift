import SwiftUI

/// Displays the checked command and exact outgoing data separately from the website.
struct AssistantReview: View {
    /// A single nontransferable request.
    let review: BrowserAssistant.Review
    /// Completes this request once.
    let answer: (Bool, BrowserAssistant.Options) -> Void
    @Environment(\.appearsActive) private var active
    @Environment(\.plumeTheme) private var theme
    @State private var options = BrowserAssistant.Options()
    @State private var ready = false

    private var title: LocalizedStringResource {
        switch review.action.tool {
        case .open: "Open this page?"
        case .site: "Share this site?"
        case .read: "Share this excerpt?"
        case .headings: "Share these headings?"
        case .links: "Share these links?"
        case .find: "Share this search result?"
        case .back: "Go back one page?"
        case .forward: "Go forward one page?"
        case .reload: "Reload this page?"
        case .larger: "Zoom in?"
        case .smaller: "Zoom out?"
        case .reset: "Reset zoom?"
        case .status: "Share page status?"
        case .inspect: "Share this page structure?"
        case .scroll: "Scroll this page?"
        case .reveal: "Show this text on the page?"
        case .engine: "Switch engines and reload?"
        case .scripts: "Allow JavaScript and reload?"
        case .select, .create, .edit, .bookmark, .route, .proxy: "Review in Plume"
        }
    }

    var body: some View {
        Text(title).font(.title3.bold()).accessibilityAddTraits(.isHeader)
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.space) {
                if let site = review.action.address?.authority ?? review.site {
                    Text(verbatim: site).font(.body.monospaced().bold())
                }
                if !review.action.detail.isEmpty {
                    Text(verbatim: review.action.detail).font(.body.monospaced())
                }
                if review.action.tool == .open {
                    Divider()
                    Toggle("Automatic browsing", isOn: $options.automatic)
                        .accessibilityIdentifier("automaticBrowsing")
                    Text(
                        "The client can browse and share page content with its provider without asking. Saved changes still need approval."
                    )
                    .font(Theme.body.weight(.medium))
                }
                if review.offersSessionScripts {
                    Toggle("JavaScript for this session", isOn: $options.sessionScripts)
                        .accessibilityIdentifier("sessionScripts")
                    Text(
                        "Allow scripts on all WebKit sites until you end this session. Scripts can send network requests."
                    )
                    .font(Theme.body.weight(.medium))
                }
                if let output = review.output {
                    Text("The client may send this information to its provider.").fontWeight(.medium)
                    Divider()
                    Text(verbatim: output)
                }
            }
            .foregroundStyle(theme.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        }
        HStack {
            Button("Decline") { answer(false, .init()) }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("declineAssistant")
            Button(approvalLabel) {
                answer(true, options)
            }
            .disabled(!ready || !active)
            .accessibilityIdentifier("allowAssistant")
        }
        .controlSize(.large)
        .task {
            do { try await Task.sleep(for: Theme.shieldDelay) } catch { return }
            ready = true
        }
    }

    private var approvalLabel: LocalizedStringKey {
        if options.automatic { return "Allow session" }
        if options.sessionScripts { return "Allow" }
        return review.action.tool == .scripts ? "Allow this site" : "Allow once"
    }
}

#if DEBUG
    #Preview {
        VStack {
            AssistantReview(
                review: .init(
                    id: UUID(), action: .init(tool: .read), site: "birds.example",
                    output: String(repeating: "Flight feathers ", count: 250))
            ) { _, _ in }
        }.frame(width: Theme.question, height: Theme.commandHeight)
    }
#endif
