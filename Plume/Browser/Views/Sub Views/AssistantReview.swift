import SwiftUI

/// Displays the checked command and exact outgoing data separately from the website.
struct AssistantReview: View {
    /// A single nontransferable request.
    let review: BrowserAssistant.Review
    /// Completes this request once.
    let answer: (Bool) -> Void
    @Environment(\.appearsActive) private var active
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
                if let output = review.output {
                    Text("The client may send this information to its provider.").fontWeight(.medium)
                    Divider()
                    Text(verbatim: output)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        }
        HStack {
            Button("Decline") { answer(false) }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("declineAssistant")
            Button("Allow once") { answer(true) }
                .disabled(!ready || !active)
                .accessibilityIdentifier("allowAssistant")
        }
        .controlSize(.large)
        .task {
            do { try await Task.sleep(for: Theme.shieldDelay) } catch { return }
            ready = true
        }
    }
}

#if DEBUG
    #Preview {
        VStack {
            AssistantReview(
                review: .init(
                    id: UUID(), action: .init(tool: .read), site: "birds.example",
                    output: String(repeating: "Flight feathers ", count: 250))
            ) { _ in }
        }.frame(width: Theme.question, height: Theme.commandHeight)
    }
#endif
