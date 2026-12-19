import SwiftUI

/// The opt-in switch and last verified update in General settings.
struct SyncView: View {
    /// The ordinary installation's sync coordinator.
    let model: SyncModel
    @Environment(\.plumeTheme) private var theme

    @State private var choosing = false

    var body: some View {
        Section {
            HStack {
                Image(systemName: "icloud").foregroundStyle(.tint).accessibilityHidden(true)
                Toggle(
                    "Sync with iCloud",
                    isOn: Binding(
                        get: { model.enabled },
                        set: { value in
                            if value && model.needsChoice { choosing = true } else { model.enable(value) }
                        })
                )
                .toggleStyle(.switch).disabled(!model.available).accessibilityIdentifier("cloudSwitch")
            }
            if model.enabled {
                HStack {
                    if model.running {
                        ProgressView().controlSize(.small)
                        Text("Syncing…")
                    } else if let issue = model.issue {
                        switch issue {
                        case .account: Text("Check your original iCloud account.")
                        case .invalid: Text("Sync paused to protect your data.")
                        case .offline: Text("Couldn’t sync. Try again when online.")
                        case .busy: Text("Couldn’t sync. Try again in a moment.")
                        case .full: Text("This collection is too large to sync.")
                        }
                    } else if let date = model.last {
                        Text("Last synced \(date, format: .dateTime.month().day().hour().minute())")
                    }
                    Spacer()
                    Button("Sync now") { model.refresh() }.disabled(model.running)
                }.font(.callout)
            }
        } footer: {
            if model.available {
                Text(
                    "Sync spaces, pins, bookmarks and space link rules. History, private windows and site permissions stay on this Mac."
                ).foregroundStyle(theme.muted)
            } else {
                Text("Requires a Plume build signed for iCloud.").foregroundStyle(theme.muted)
            }
        }
        .alert("Where did Plume last sync successfully?", isPresented: $choosing) {
            Button("Development") { model.enable(true, previous: .development) }
            Button("Production") { model.enable(true, previous: .production) }
            Button("Cancel", role: .cancel) {}
        } message: {
            if model.environment == .production {
                Text(
                    "Choose Development if you last synced in a test build. Plume will merge this Mac’s saved items with Production, starting a collection if needed. Choose Production to continue a previous sync there."
                )
            } else {
                Text(
                    "This build uses Development. Choose Production only if your last sync was there and you want to merge this Mac’s saved items into the test database."
                )
            }
        }
    }
}
