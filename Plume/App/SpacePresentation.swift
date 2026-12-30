import SwiftUI

/// Provides space management from the sidebar and keyboard.
struct SpacePresentation: ViewModifier {
    /// The registry for ordinary browsing, absent in a private window.
    let directory: SpaceDirectory?
    /// The current ordinary profile.
    let selected: UUID
    /// The selected page's visible space controls.
    @Binding var editing: Bool
    /// Requests activation after a confirmed choice.
    let choose: (UUID) -> Void

    func body(content: Content) -> some View {
        content
            .accessibilityHidden(true, isEnabled: editing)
            .sheet(isPresented: $editing) {
                if let directory, directory.failed && !directory.loaded {
                    VStack(spacing: Theme.indent) {
                        Label("Spaces are unavailable.", systemImage: "exclamationmark.triangle")
                        Button("Done") { editing = false }.keyboardShortcut(.cancelAction)
                    }
                    .padding(Theme.margin)
                    .task { await directory.load() }
                } else if let directory {
                    SpacesView(
                        items: directory.listings, selected: selected, initial: directory.initial,
                        cleanupPending: directory.cleanupPending,
                        save: { await directory.save($0, removing: $1) }, choose: choose
                    )
                    .background(PresentationLabel(name: String(localized: "Spaces")))
                }
            }
    }
}
