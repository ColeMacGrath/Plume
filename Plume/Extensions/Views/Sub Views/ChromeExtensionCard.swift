import SwiftUI

/// Shows one Chrome extension with its access, settings and removal.
struct ChromeExtensionCard: View {
    /// The installed extension.
    let item: ChromeStore.Item
    /// The app’s installer.
    let store: ChromeStore
    /// Opens the extension’s own settings in the browser window, and reports whether it could.
    let openSettings: (ChromeExtension) -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var removing = false
    @State private var working = false
    @State private var problem: LocalizedStringKey?
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: Theme.inset) {
                HStack(spacing: Theme.inset) {
                    ChromeIcon(data: item.icon)
                    VStack(alignment: .leading) {
                        Text(verbatim: item.details.name).font(.headline)
                        if item.next == nil {
                            Text("Version \(item.details.version)").font(.callout).foregroundStyle(theme.muted)
                        } else {
                            Text("Updates when Chromium next starts").font(.callout).foregroundStyle(theme.muted)
                        }
                    }
                    Spacer()
                    if working { ProgressView().controlSize(.small) }
                    if item.details.options != nil {
                        Button("Settings") {
                            if openSettings(item.details) {
                                dismiss()
                            } else {
                                problem = "Open a browser window in this space first."
                            }
                        }
                    }
                    Button("Remove…") { removing = true }
                }
                .disabled(working)
                if let problem { Text(problem).foregroundStyle(theme.muted) }
                DisclosureGroup("Access") {
                    ChromeAccess(details: item.details)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, Theme.gap)
                }
            }
            .padding(Theme.inset)
        }
        .confirmationDialog("Remove “\(item.details.name)”?", isPresented: $removing) {
            Button("Remove", role: .destructive) { remove() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This deletes the extension and everything it saved, in every space. Open Chromium pages reload now.")
        }
    }

    private func remove() {
        working = true
        problem = nil
        Task {
            if !(await store.remove(item.id)) { problem = "Chromium couldn’t remove this extension. Try again." }
            working = false
        }
    }
}
