import SwiftUI

/// Says once that sync is on, before anything leaves the device.
struct SyncNotice: ViewModifier {
    /// The ordinary installation’s sync coordinator.
    let model: SyncModel
    /// Whether this window is in front, so only one of them asks.
    let isActive: Bool
    @State private var window = UUID()

    /// What decides which window asks.
    ///
    /// The coordinator can arrive after the window is already in front.
    private struct Turn: Equatable {
        let isActive: Bool
        let model: ObjectIdentifier
        let isFree: Bool
    }

    func body(content: Content) -> some View {
        content.alert(
            "Plume syncs with iCloud",
            isPresented: Binding {
                model.needsNotice && model.noticeWindow == window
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
        // The alert takes the front from its own window on the Mac, so losing it must not close the alert again.
        .onChange(
            of: Turn(
                isActive: isActive, model: ObjectIdentifier(model),
                isFree: model.needsNotice && model.noticeWindow == nil), initial: true
        ) {
            if isActive { model.claimNotice(for: window) }
            #if os(iOS)
                if !isActive { model.releaseNotice(from: window) }
            #endif
        }
        .onDisappear { model.releaseNotice(from: window) }
    }
}

#if DEBUG
    #Preview { Text(verbatim: "Plume").modifier(SyncNotice(model: SyncModel(), isActive: true)) }
#endif
