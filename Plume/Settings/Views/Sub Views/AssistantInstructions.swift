import SwiftUI

/// Gives the owner a selectable preview before explicitly copying a local executable path.
struct AssistantInstructions: View {
    /// Returns to General without moving to another Settings pane.
    let dismiss: () -> Void
    @Environment(\.plumeTheme) private var theme
    @State private var setup = AssistantSetup.codex
    @State private var copied: Bool?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.group) {
            Text("Set up an MCP assistant").font(.title2.bold())
            LabeledContent("Client") {
                ChoiceMenu(selected: AssistantSetup.allCases.firstIndex(of: setup)) {
                    ForEach(AssistantSetup.allCases, id: \.self) { option in
                        Button {
                            setup = option
                        } label: {
                            Text(option.title)
                        }
                    }
                } label: {
                    Text(setup.title)
                }
                .accessibilityLabel("Client")
                .accessibilityValue(Text(setup.title))
                .accessibilityIdentifier("assistantClient")
            }
            .onChange(of: setup) { copied = nil }
            Text(setup.help).fixedSize(horizontal: false, vertical: true)
            let snippet = setup.snippet(executable: Bundle.main.executableURL?.path(percentEncoded: false))
            if let snippet {
                ScrollView {
                    Text(verbatim: snippet)
                        .font(.system(.body, design: .monospaced, weight: .medium))
                        .foregroundStyle(theme.ink)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(Theme.inset)
                }
                .frame(height: Theme.minimum.height / 3)
                .background(theme.ink.opacity(theme.dark ? 0.06 : 0.05), in: .rect(cornerRadius: Theme.cardRadius))
            } else {
                Text("This build’s path can’t be copied safely.")
            }
            Text("Use a trusted client. It can send approved results to its provider. Copy a new setup if Plume moves.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Copy Setup", systemImage: "doc.on.doc") {
                    guard let snippet else { return }
                    let board = NSPasteboard.general
                    board.clearContents()
                    copied = board.setString(snippet, forType: .string)
                }
                .disabled(snippet == nil)
                .accessibilityIdentifier("copyAssistantSetup")
                if let copied {
                    Text(copied ? LocalizedStringKey("Copied") : LocalizedStringKey("Copy failed"))
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(Theme.outer)
        .frame(width: Theme.settingsPane.width - 2 * Theme.outer)
    }
}

#if DEBUG
    #Preview { AssistantInstructions(dismiss: {}) }
#endif
