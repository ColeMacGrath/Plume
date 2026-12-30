import SwiftUI

/// Lists the commands of one Chrome extension with their keys.
struct ChromeKeys: View {
    /// The installed extension.
    let item: ChromeStore.Item
    /// The app’s installer, which keeps the person’s keys.
    let store: ChromeStore
    @State private var refused: String?
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        let keys = store.keys(of: item)
        VStack(alignment: .leading, spacing: Theme.gap) {
            ForEach(item.details.commands) { command in
                HStack(spacing: Theme.gap) {
                    VStack(alignment: .leading) {
                        // The control beside it already says this name.
                        title(command).accessibilityHidden(true)
                        // Keys can also become taken later, by a menu or an extension that is on again.
                        if refused == command.id || (keys[command.id] == nil && wants(command)) {
                            Text("Plume or another extension already uses these keys.")
                                .font(.callout).foregroundStyle(theme.muted)
                        }
                    }
                    Spacer()
                    ChromeKeyField(name: title(command), keys: keys[command.id]) { chosen in
                        refused = store.setKeys(chosen, for: command.id, of: item.id) ? nil : command.id
                    }
                }
            }
            Text("They work while a Chromium page is in front.").font(.callout).foregroundStyle(theme.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func wants(_ command: ChromeExtension.Command) -> Bool {
        item.choice.shortcuts[command.id].map { !$0.isEmpty } ?? (command.keys != nil)
    }

    private func title(_ command: ChromeExtension.Command) -> Text {
        command.id == ChromeExtension.Command.button ? Text("Activate the extension") : Text(verbatim: command.title)
    }
}
