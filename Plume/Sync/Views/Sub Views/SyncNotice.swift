import SwiftUI

/// Says once that sync is on, before anything leaves the device.
struct SyncNotice: ViewModifier {
    /// The ordinary installation’s sync coordinator.
    let model: SyncModel
    /// Whether this window is in front, so only one of them asks.
    let isActive: Bool

    func body(content: Content) -> some View {
        content.alert(
            "Plume syncs with iCloud",
            isPresented: Binding {
                isActive && model.needsNotice
            } set: { _ in
                // Only a button decides.
            }
        ) {
            Button("OK") { model.confirm() }
            Button("Turn off", role: .cancel) { model.enable(false) }
        } message: {
            Text(
                "Your spaces, pinned sites, bookmarks and link rules travel through your own iCloud account to your other devices. You can change this in Settings."
            )
        }
    }
}

#if DEBUG
    #Preview { Text(verbatim: "Plume").modifier(SyncNotice(model: SyncModel(), isActive: true)) }
#endif
