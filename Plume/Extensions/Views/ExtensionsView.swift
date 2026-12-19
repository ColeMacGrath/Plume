import SwiftUI

/// Lists the two supported providers and the rights each requests in this space.
struct ExtensionsView: View {
    /// Resolves the focused ordinary space only when its extension window is visible.
    let resolveHost: () -> ExtensionHost?
    /// Routes a verified provider to its ordinary browser window.
    var openSettings: (BrowserAddon, ExtensionHost) async -> Bool = { _, _ in false }
    /// The last ordinary space that owns these grants.
    var spaceName: String?
    @Environment(\.plumeTheme) private var theme
    @State private var visible = false

    var body: some View {
        let host = visible ? resolveHost() : nil
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.indent) {
                HStack {
                    Label("Extensions", systemImage: "puzzlepiece.extension")
                        .font(Theme.heading)
                    Spacer()
                    if let spaceName { SettingsSpace(name: spaceName) }
                }
                Text("Only in this space. Private windows never share these extensions.")
                    .foregroundStyle(theme.muted)
                ForEach(BrowserAddon.allCases, id: \.self) { addon in
                    ExtensionCard(
                        addon: addon, host: host, state: state(addon, host: host), openSettings: openSettings
                    )
                    .id(host.map(ObjectIdentifier.init))
                }
                if host == nil {
                    Text("Extensions need an ordinary space with local storage.")
                        .font(.callout).foregroundStyle(theme.muted)
                }
            }
            .padding(Theme.margin)
        }
        .frame(minWidth: Theme.message + Theme.margin, minHeight: Theme.commandHeight)
        .foregroundStyle(theme.ink)
        .onAppear { visible = true }
        .onDisappear { visible = false }
    }

    private func state(_ addon: BrowserAddon, host: ExtensionHost?) -> AddonState {
        #if DEBUG
            if host == nil, CommandLine.arguments.contains("-preview-extensions"), addon == .blocker {
                return .review(
                    ExtensionRights(
                        permissions: ["declarativeNetRequest", "scripting", "storage"],
                        sites: ["<all_urls>"]))
            }
        #endif
        return host?.states[addon] ?? .off
    }
}
