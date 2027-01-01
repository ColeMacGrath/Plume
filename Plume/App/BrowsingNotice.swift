import SwiftUI

/// Shows what ``PageWarning`` says about the page in front, once for each reason.
///
/// A blocked device is explained for ten seconds, and again when the site asks again. A warning that a person closed
/// stays closed until another document opens, so a website can’t bring it back over its own page.
struct BrowsingNotice: ViewModifier {
    /// The foreground browser document.
    let page: PageNavigation?
    /// Suppresses the notice during prompts, transitions and full-screen media.
    let visible: Bool
    /// Whether the owner requested Chromium protection.
    let safeBrowsing: Bool
    #if os(iOS)
        /// The window, which knows where the notice has room.
        let stage: Stage
        @Environment(\.accessibilityVoiceOverEnabled) private var readsAloud
        @Environment(\.accessibilitySwitchControlEnabled) private var usesSwitches
    #endif
    @State private var outageShown = false
    @State private var showing = false
    @State private var hovering = false
    @State private var previous: ObjectIdentifier?
    @State private var finished: Cause?
    @State private var closed: Cause?
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.plumeTheme) private var theme

    /// One reason to show the notice.
    private struct Cause: Equatable {
        let document: UUID
        let warning: PageWarning
        /// Grows each time the system refuses a device.
        let refusal: Int

        /// Whether both say the same about the same document, however often the site asked.
        func repeats(_ other: Cause?) -> Bool { document == other?.document && warning == other?.warning }
    }

    func body(content: Content) -> some View {
        let current = page.map(ObjectIdentifier.init)
        let warning = PageWarning(page, safeBrowsing: safeBrowsing)
        let cause = page.flatMap { page in
            warning.map { Cause(document: page.searchIdentity, warning: $0, refusal: page.systemDenials) }
        }
        content.overlay(alignment: .top) {
            if visible, showing, let warning {
                card(warning) { close(cause) }
                    .onHover { hovering = $0 }
                    .accessibilityAction(.escape) { close(cause) }
                    .onAppear { AccessibilityNotification.Announcement(warning.text).post() }
                    .onDisappear { hovering = false }
                    .id(warning.text)
                    .task(id: waits) {
                        guard !waits else { return }
                        do { try await Task.sleep(for: .seconds(warning.device == nil ? 4 : 10)) } catch { return }
                        finished = cause
                        dismiss()
                    }
            }
        }
        #if !PLUME_STORE
            .onChange(of: safeBrowsing) { if !safeBrowsing { outageShown = false } }
            .onChange(of: page?.threatChecked) { if page?.threatChecked == true { outageShown = false } }
        #endif
        .onChange(of: current) { showing = false }
        .onChange(of: visible ? cause : nil, initial: true) {
            guard visible, let cause, let page else { showing = false; return }
            if cause.warning.device != nil {
                guard cause != finished, !cause.repeats(closed) else { return }
                show()
                return
            }
            #if !PLUME_STORE
                if page.engine == .chromium {
                    guard !outageShown else { return }
                    outageShown = true
                    show()
                    return
                }
            #endif
            guard previous != current else { return }
            previous = current
            show()
        }
    }

    #if os(macOS)
        /// Whether the pointer or the keyboard is on the notice, so it doesn’t leave yet.
        private var waits: Bool { hovering || focused }

        private func card(_ warning: PageWarning, close: @escaping () -> Void) -> some View {
            HStack(spacing: Theme.gap) {
                Image(systemName: warning.symbol)
                    .accessibilityHidden(true)
                Text(verbatim: warning.text)
                    .font(Theme.body.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                Button("Dismiss", systemImage: "xmark.circle", action: close)
                    .labelStyle(.iconOnly).focused($focused)
            }
            .padding(Theme.inset)
            .frame(maxWidth: Theme.line)
            .foregroundStyle(theme.ink)
            .background {
                RoundedRectangle(cornerRadius: Theme.noticeRadius)
                    .fill(theme.surface)
                    .shadow(color: theme.shadow, radius: Theme.space)
            }
            .padding(.top, Theme.outer)
            .transition(still ? .identity : .move(edge: .top))
        }

        private func show() { showing = true }

        private func dismiss() {
            withAnimation(still ? nil : .easeOut(duration: Theme.questionFade)) { showing = false }
        }
    #else
        /// Whether the notice stays until someone closes it.
        ///
        /// Ten seconds are too few to find it by ear or with a switch.
        private var waits: Bool {
            #if DEBUG
                // A test takes its time to look: -uitest-notice-stays YES.
                if UserDefaults.standard.bool(forKey: "uitest-notice-stays") { return true }
            #endif
            return hovering || focused || readsAloud || usesSwitches
        }

        private func card(_ warning: PageWarning, close: @escaping () -> Void) -> some View {
            PageNoticeCard(warning: warning, stage: stage, focus: $focused, close: close)
                .transition(.opacity.combined(with: .scale(still ? 1 : 0.92, anchor: .bottom)))
        }

        private func show() { stage.animate(Feel.drop) { showing = true } }

        private func dismiss() { stage.animate(Feel.drop) { showing = false } }
    #endif

    private func close(_ cause: Cause?) {
        closed = cause
        dismiss()
    }
}
