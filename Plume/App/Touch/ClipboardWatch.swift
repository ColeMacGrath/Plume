// plume-allow: only UIPasteboard tells that the clipboard changed.
import SwiftUI

/// Keeps the visit to a copied website current where no finger on the address announces it.
///
/// The sidebar style, VoiceOver and Switch Control list their actions before anyone touches them.
struct ClipboardWatch: ViewModifier {
    /// The window.
    let stage: Stage
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var switchControl

    func body(content: Content) -> some View {
        let isNeeded = phase == .active && (stage.isMac || voiceOver || switchControl)
        content
            .onChange(of: isNeeded, initial: true) { if isNeeded { stage.checkClipboard() } }
            .onReceive(NotificationCenter.default.publisher(for: UIPasteboard.changedNotification)) { _ in
                if isNeeded { stage.checkClipboard() }
            }
    }
}
