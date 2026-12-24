import SwiftUI

/// Chooses the engine that opens a space's pages unless a site has its own choice.
struct EngineSettings: View {
    /// The space's engine rules.
    let choice: EngineChoice
    /// Invoked only for a deliberate choice, never when the window appears.
    let select: (EngineKind) -> Void
    /// The space whose saved website data can be removed.
    var spaceName: String = ""
    @Environment(\.plumeTheme) private var theme
    @State private var confirmReset = false

    var body: some View {
        @Bindable var choice = choice
        VStack(alignment: .leading, spacing: Theme.gap) {
            Label("Browser engine", systemImage: "square.2.layers.3d").font(Theme.questionTitle)
            Picker("Open pages with", selection: Binding(get: { choice.standard }, set: { select($0) })) {
                ForEach(EngineKind.allCases, id: \.self) { kind in
                    Text(kind.title).tag(kind)
                }
            }
            .pickerStyle(.segmented)
            .disabled(!choice.available)
            .accessibilityIdentifier("defaultEngine")
            if choice.available {
                SafeBrowsingSettings()
                Toggle("Temporary Chromium storage", isOn: $choice.temporary)
                Toggle("Block third-party cookies in Chromium", isOn: $choice.blockThirdParty)
                Text(
                    "Changes apply to new pages. Temporary sign-ins end when the engine closes. Switching back restores saved data. Private windows block third-party cookies."
                )
                .font(Theme.body.weight(.medium)).foregroundStyle(theme.ink)
                Button("Reset saved Chromium data…", role: .destructive) { confirmReset = true }
                    .disabled(choice.resetting)
                    .confirmationDialog("Reset saved Chromium data?", isPresented: $confirmReset) {
                        Button("Reset", role: .destructive) { Task { await choice.resetProfile() } }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text(
                            "All Chromium sites in \(spaceName) will sign out and lose saved website data. WebKit, bookmarks, history and files stay."
                        )
                    }
                if choice.resetPending {
                    Text(
                        "Removal pending. Close Chromium tabs, restart Plume and check again. New pages use temporary storage."
                    )
                    Button("Check removal") { Task { await choice.resetProfile() } }.disabled(choice.resetting)
                }
                Text(
                    "Changing engines can reload the current tab. Save your work first. Sign-ins stay with each engine. Site rules below, or Page → Engine for This Site, set exceptions."
                )
                .font(Theme.body.weight(.medium)).foregroundStyle(theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Chromium isn’t included in this copy of Plume.").foregroundStyle(theme.ink)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
