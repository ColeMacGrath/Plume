import SwiftUI

/// Connects one user's Safe Browsing API key without exposing an existing value.
struct SafeBrowsingSettings: View {
    @Environment(\.plumeTheme) private var theme
    @State private var input = ""
    @State private var editing = false
    @State private var confirmRemoval = false
    private let service = SafeBrowsing.shared

    var body: some View {
        @Bindable var preferences = service
        VStack(alignment: .leading, spacing: Theme.gap) {
            Toggle("Google Safe Browsing in Chromium", isOn: $preferences.enabled)
                .disabled(service.saving)
            if service.enabled {
                Text(
                    "For personal, noncommercial use. Google receives short address hash prefixes and your connection’s IP for eligible HTTPS pages, including in private windows. Checks can miss threats or flag safe sites by mistake."
                )
                .font(.callout).foregroundStyle(theme.muted)
                if service.connected {
                    Label("Key added. Checks start on the next navigation.", systemImage: "key")
                } else {
                    Label(
                        "Unavailable until you add your own Safe Browsing API key.",
                        systemImage: "exclamationmark.shield")
                }
                if editing || !service.connected {
                    SecureField("Safe Browsing API key", text: $input)
                        .textFieldStyle(.roundedBorder).autocorrectionDisabled()
                        .disabled(service.saving)
                        .onChange(of: input) { if input.utf8.count > 128 { input = "" } }
                    Text(
                        BrowsingKey.persistent
                            ? String(localized: "Saved only in this Mac’s Keychain. The key never goes to Chromium.")
                            : String(localized: "This build keeps the key in memory until you quit Plume.")
                    )
                    .font(.callout).foregroundStyle(theme.muted)
                    HStack {
                        Button("Use Key") {
                            let value = input
                            input = ""
                            Task {
                                await service.change(value)
                                editing = service.failed
                            }
                        }.disabled(!BrowsingKey.valid(input) || service.saving)
                        if editing {
                            Button("Cancel") {
                                input = ""; editing = false
                            }
                        }
                    }
                } else {
                    Button("Replace Key…") { editing = true }
                }
            } else {
                Text("Off in ordinary and private Chromium windows. WebKit fraud warnings are separate.")
                    .font(.callout).foregroundStyle(theme.muted)
            }
            if service.connected {
                Button("Forget Key…", role: .destructive) { confirmRemoval = true }
                    .disabled(service.saving)
                    .confirmationDialog("Forget the Safe Browsing key on this Mac?", isPresented: $confirmRemoval) {
                        Button("Forget Key", role: .destructive) {
                            input = ""
                            editing = false
                            Task { await service.change(nil) }
                        }
                        Button("Cancel", role: .cancel) {}
                    }
            }
            if service.failed {
                Text("Plume couldn’t update the key. Check Keychain access and try again.")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .task { await service.prepare() }
        .onChange(of: service.enabled) {
            input = ""; editing = false
        }
        .onDisappear { input = "" }
    }
}
