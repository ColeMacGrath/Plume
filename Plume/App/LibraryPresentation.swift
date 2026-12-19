import SwiftUI

/// Connects a scoped library sheet to the window’s new-tab command.
struct LibraryPresentation: ViewModifier {
    /// The active sheet if one was requested.
    @Binding var library: LibraryBrowser?
    /// Whether the window is ready to accept commands.
    let ready: Bool
    /// Whether a competing prompt owns the window.
    let blocked: Bool
    /// Tab capacity for opening a result.
    let tabs: TabsModel
    /// Presents an offline sample on request.
    let show: ((LibraryCollection, Bool) -> Void)?
    /// The validated navigation path.
    let visit: (CommandMatch.Action) -> Void

    func body(content: Content) -> some View {
        content
            .accessibilityHidden(true, isEnabled: library != nil)
            .sheet(item: $library) { browser in
                LibraryView(model: browser) { site in
                    guard ready, tabs.session.tabs.count < 1000, !blocked else { return false }
                    library = nil
                    visit(.visit(site))
                    return true
                } close: {
                    library = nil
                }
                .background(PresentationLabel(name: String(localized: "Library")))
            }
            #if DEBUG
                .onChange(of: ready, initial: true) {
                    if ready && CommandLine.arguments.contains("-preview-archive") { show?(.archive, false) }
                    if ready && CommandLine.arguments.contains("-preview-library") { show?(.history, false) }
                }
            #endif
    }
}
