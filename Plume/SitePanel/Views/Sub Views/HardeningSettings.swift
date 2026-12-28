import SwiftUI

/// Chooses which WebKit pages start with additional isolation.
struct HardeningSettings: View {
    /// The global and private switches.
    let preferences: Hardening
    /// The current ordinary space, hidden while browsing privately on touch devices.
    let space: HardeningChoice?
    /// The name of the ordinary space that owns the switch.
    let name: String

    #if os(macOS)
        @Environment(\.plumeTheme) private var theme
    #endif

    var body: some View {
        #if os(macOS)
            VStack(alignment: .leading, spacing: Theme.gap) {
                Label("Hardened browsing", systemImage: "shield.lefthalf.filled").font(Theme.questionTitle)
                choices
                note.foregroundStyle(theme.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        #else
            Section {
                choices
            } header: {
                Text("Hardened browsing").foregroundStyle(Color.primary)
            } footer: {
                note.foregroundStyle(.primary)
            }
        #endif
    }

    private var note: some View {
        Text(
            "WebKit isolates pages and runs JavaScript more slowly. Site choices still apply. Reload open pages to use changes."
        )
        .font(Theme.note)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var choices: some View {
        @Bindable var all = preferences.all
        @Bindable var privateTabs = preferences.scope
        return Group {
            Toggle("All websites", isOn: $all.enabled)
                .accessibilityIdentifier("hardenAll")
            if let space {
                @Bindable var choice = space
                Toggle("In \(name)", isOn: all.enabled ? .constant(true) : $choice.enabled)
                    .disabled(all.enabled)
                    .accessibilityIdentifier("hardenSpace")
            }
            Toggle("Private browsing", isOn: all.enabled ? .constant(true) : $privateTabs.enabled)
                .disabled(all.enabled)
                .accessibilityIdentifier("hardenPrivate")
            if all.failed || privateTabs.failed || space?.failed == true {
                Label(
                    "Plume couldn’t save this choice. Hardened browsing stays on for now.",
                    systemImage: "exclamationmark.shield"
                )
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

#if DEBUG
    #Preview("Space") {
        let settings = SettingsModel()
        HardeningSettings(
            preferences: settings.privateHardening, space: settings.hardening(for: UUID()).scope, name: "Studio"
        )
        .padding()
    }
    #Preview("Private") {
        HardeningSettings(preferences: SettingsModel().privateHardening, space: nil, name: "").padding()
    }
#endif
