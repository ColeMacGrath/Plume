import SwiftUI

/// The page over locked private tabs, with the ways on from it.
struct LockedPage: View {
    /// Whether the device has no passcode, so nobody can be asked.
    let hasNoPasscode: Bool
    /// Asks the system who is there, or shows the tabs when it can’t.
    let show: () -> Void
    /// Goes back to the ordinary tabs.
    let leave: () -> Void
    /// Closes every private tab.
    let close: () -> Void

    var body: some View {
        ScenePage(scene: .lock, title: "Private browsing is locked", backdrop: .black) {
            if hasNoPasscode {
                Text(
                    "This device has no passcode, so Plume can’t check who is there. Anyone holding it can show these tabs."
                )
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            }
            Button(hasNoPasscode ? "Show" : "Unlock", action: show).prominent().rehearses()
            Button("Back to other tabs", action: leave)
            Button("Close private tabs", role: .destructive, action: close)
        }
        .buttonStyle(.glass)
        .controlSize(.large)
    }
}

#if DEBUG
    #Preview("Passcode") { LockedPage(hasNoPasscode: false, show: {}, leave: {}, close: {}) }
    #Preview("No passcode") { LockedPage(hasNoPasscode: true, show: {}, leave: {}, close: {}) }
#endif
