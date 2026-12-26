import LocalAuthentication
import SwiftUI

/// Covers private browsing whenever Plume leaves the screen, and asks who is there before it shows again.
struct PrivateLock: ViewModifier {
    /// The window.
    let stage: Stage
    @Environment(\.scenePhase) private var phase
    /// Whether private tabs wait for their owner.
    @State private var isLocked = false
    @State private var isAsking = false
    /// The question comes by itself once.
    ///
    /// After a no, the button asks again.
    @State private var hasAsked = false

    func body(content: Content) -> some View {
        let browser = stage.browser, isPrivate = browser.space.isPrivate
        content
            .overlay {
                // The system takes its picture for the app switcher while Plume is inactive.
                if isPrivate, isLocked || phase != .active { cover }
            }
            .onChange(of: phase) {
                guard phase == .background, browser.secret != nil else { return }
                isLocked = true
                hasAsked = false
                if isPrivate { stage.sheet = nil }
            }
            .onChange(of: browser.secret == nil) { _, isGone in if isGone { isLocked = false } }
            .task(id: isPrivate && isLocked && phase == .active) {
                if isPrivate, isLocked, phase == .active, !hasAsked { await unlock() }
            }
    }

    private var cover: some View {
        ZStack {
            Rectangle().fill(.black)
            if isLocked {
                VStack(spacing: 20) {
                    Image(systemName: "theatermasks.fill").font(.largeTitle).accessibilityHidden(true)
                    Text("Private browsing is locked").font(.title3.weight(.semibold))
                    Button("Unlock") { Task { await unlock() } }.fontWeight(.semibold)
                    Button("Back to other tabs") { stage.browser.leavePrivate() }
                    Button("Close private tabs", role: .destructive) { stage.browser.endPrivate() }
                }
                .buttonStyle(.glass)
                .controlSize(.large)
                .padding(24)
            }
        }
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
        .accessibilityAddTraits(.isModal)
    }

    private func unlock() async {
        guard !isAsking else { return }
        isAsking = true
        hasAsked = true
        defer { isAsking = false }
        let reason = String(localized: "Show your private tabs")
        do {
            if try await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) {
                isLocked = false
            }
        } catch LAError.passcodeNotSet {
            // A device without a passcode has nobody to ask for.
            isLocked = false
        } catch {
            // It stays locked, and the button asks again.
        }
    }
}
