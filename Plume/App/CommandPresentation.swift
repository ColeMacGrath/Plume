import SwiftUI

/// Keeps focus and pointer events inside a window's command bar until dismissal.
struct CommandPresentation: ViewModifier {
    /// Presentation request from a menu or a tab control.
    @Binding var command: Bool
    /// The field that opened the command bar, absent for a keyboard or menu request.
    let startSearch: (frame: CGRect, draft: String)?
    /// Window-local result sources.
    let source: WindowCommands
    /// Whether the command field can currently be presented.
    let blocked: Bool
    /// Whether an app-level warning owns the window.
    let covered: Bool
    /// Performs a selected action.
    let performCommand: (CommandMatch.Action) -> Void
    /// Takes words that mean something to Plume itself.
    let intercept: (String) -> Bool
    @Environment(\.accessibilityReduceMotion) private var still

    func body(content: Content) -> some View {
        let presenting = command && !blocked
        ZStack {
            content
                .disabled(covered || presenting)
                .allowsHitTesting(!covered && !presenting)
                .accessibilityHidden(true, isEnabled: covered || presenting)
            if presenting {
                CommandBarView(
                    service: source.service, lookup: source.matches, inside: source.inside, choose: performCommand,
                    dismiss: { command = false },
                    pageLoading: source.tabs.current?.navigation.isLoading == true
                        || source.tabs.companion?.navigation.isLoading == true,
                    intercept: intercept, startSearch: startSearch
                )
                .ignoresSafeArea(.container, edges: .top)
                .transition(.opacity)
                .onDisappear { source.tabs.current?.takeInput() }
            }
        }
        .animation(still ? nil : .smooth(duration: Theme.questionFade), value: presenting)
        .onChange(of: blocked) { if blocked { command = false } }
    }
}
