import LocalAuthentication
import SwiftUI

/// Covers private browsing whenever Plume leaves the screen, and asks who is there before it shows again.
struct PrivateLock: ViewModifier {
    /// The window.
    let stage: Stage
    @Environment(\.scenePhase) private var phase
    @State private var authentication: LAContext?
    /// The question comes by itself once.
    ///
    /// After a no, the button asks again.
    @State private var hasAsked = false

    func body(content: Content) -> some View {
        let browser = stage.browser, isPrivate = browser.space.isPrivate
        content
            .focusedSceneValue(phase == .active && !(isPrivate && stage.privateLocked) ? stage : nil)
            .overlay {
                // The system takes its picture for the app switcher while Plume is inactive.
                if isPrivate, stage.privateLocked || phase != .active { cover }
            }
            .onChange(of: phase) {
                guard phase == .background, browser.secret != nil else { return }
                cancelUnlock()
                stage.lockPrivate()
                hasAsked = false
            }
            .onChange(of: isPrivate) { _, showingPrivate in
                // An ordinary Home Screen action can arrive while iOS is asking to show private tabs.
                if !showingPrivate { cancelUnlock() }
            }
            .onChange(of: browser.secret == nil) { _, isGone in if isGone { stage.endLock() } }
            .task(id: isPrivate && stage.privateLocked && phase == .active) {
                if isPrivate, stage.privateLocked, phase == .active, !hasAsked { await unlock(byHand: false) }
            }
    }

    private var cover: some View {
        ZStack {
            Rectangle().fill(.black).ignoresSafeArea()
            if stage.privateLocked {
                LockedPage(hasNoPasscode: stage.hasNoPasscode) {
                    Task { await unlock(byHand: true) }
                } leave: {
                    stage.browser.leavePrivate()
                } close: {
                    stage.browser.endPrivate()
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .accessibilityAddTraits(.isModal)
    }

    private func cancelUnlock() {
        authentication?.invalidate()
        authentication = nil
    }

    private func unlock(byHand: Bool) async {
        guard stage.browser.space.isPrivate, stage.privateLocked, authentication == nil else { return }
        let context = LAContext()
        authentication = context
        hasAsked = true
        defer { if authentication === context { authentication = nil } }
        var answer = Stage.Unlock.refused
        do {
            let reason = String(localized: "Show your private tabs")
            if try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) {
                answer = .confirmed
            }
        } catch LAError.passcodeNotSet {
            answer = .noPasscode
        } catch {
            // It stays locked, and the button asks again.
        }
        // The window may have gone away or changed spaces while the system asked.
        guard authentication === context, stage.browser.space.isPrivate else { return }
        stage.unlockPrivate(answer, byHand: byHand)
    }
}
