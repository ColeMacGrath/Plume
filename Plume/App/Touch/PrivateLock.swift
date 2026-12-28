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
                stage.privateLocked = true
                hasAsked = false
                if isPrivate { stage.sheet = nil }
            }
            .onChange(of: isPrivate) { _, showingPrivate in
                // An ordinary Home Screen action can arrive while iOS is asking to show private tabs.
                if !showingPrivate { cancelUnlock() }
            }
            .onChange(of: browser.secret == nil) { _, isGone in if isGone { stage.privateLocked = false } }
            .task(id: isPrivate && stage.privateLocked && phase == .active) {
                if isPrivate, stage.privateLocked, phase == .active, !hasAsked { await unlock() }
            }
    }

    private var cover: some View {
        ZStack {
            Rectangle().fill(.black).ignoresSafeArea()
            if stage.privateLocked {
                ScenePage(scene: .lock, title: "Private browsing is locked", backdrop: .black) {
                    Button("Unlock") { Task { await unlock() } }.prominent().rehearses()
                    Button("Back to other tabs") { stage.browser.leavePrivate() }
                    Button("Close private tabs", role: .destructive) { stage.browser.endPrivate() }
                }
                .buttonStyle(.glass)
                .controlSize(.large)
            }
        }
        .environment(\.colorScheme, .dark)
        .accessibilityAddTraits(.isModal)
    }

    private func cancelUnlock() {
        authentication?.invalidate()
        authentication = nil
    }

    private func unlock() async {
        guard stage.browser.space.isPrivate, stage.privateLocked, authentication == nil else { return }
        let context = LAContext()
        authentication = context
        hasAsked = true
        defer { if authentication === context { authentication = nil } }
        let reason = String(localized: "Show your private tabs")
        do {
            guard try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason),
                authentication === context, stage.browser.space.isPrivate
            else { return }
            stage.privateLocked = false
        } catch LAError.passcodeNotSet {
            guard authentication === context, stage.browser.space.isPrivate else { return }
            // A device without a passcode has nobody to ask for.
            stage.privateLocked = false
        } catch {
            // It stays locked, and the button asks again.
        }
    }
}
