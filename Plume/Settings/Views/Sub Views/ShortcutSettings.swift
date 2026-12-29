import SwiftUI

/// The keyboard choices supported by this platform’s menus.
struct ShortcutSettings: View {
    /// Preferences shared by all windows.
    let model: SettingsModel
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        Section {
            ForEach(Shortcut.allCases, id: \.self) { command in
                LabeledContent(command.label) {
                    ChoiceMenu(selected: model[command] ? 1 : 0) {
                        ForEach([false, true], id: \.self) { alternative in
                            Button {
                                model[command] = alternative
                            } label: {
                                Text(verbatim: command.binding(alternative).title)
                            }
                        }
                    } label: {
                        Text(verbatim: command.binding(model[command]).title)
                            #if os(iOS)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                                .contentShape(.rect)
                            #endif
                    }
                    #if os(macOS)
                        // On iPad, LabeledContent already combines the command and its menu title.
                        .accessibilityLabel(Text(command.label))
                        .accessibilityValue(Text(verbatim: command.binding(model[command]).title))
                    #endif
                    .accessibilityIdentifier(command.rawValue)
                }
            }
        } header: {
            Label("Keyboard shortcuts", systemImage: "keyboard").sectionText()
        } footer: {
            Text(
                "Command-W closes the current tab. After the last page, press it again on Start to close the window. Shift-Command-W closes the whole window."
            )
            .foregroundStyle(theme.muted)
        }
        Button("Restore Standard Shortcuts", action: model.reset)
            .disabled(!model.customized)
    }
}
