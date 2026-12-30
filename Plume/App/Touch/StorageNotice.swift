import SwiftUI

/// Says when tabs, history or the archive couldn’t be stored, so nobody loses anything without knowing.
struct StorageNotice: ViewModifier {
    /// The window.
    let stage: Stage
    /// Whether the device’s backup leaves the sealed files out.
    let leavesBackups: Bool
    @State private var shown: Problem?

    private enum Problem {
        case tabs, archive, history, backup

        var message: LocalizedStringKey {
            switch self {
            case .tabs: "Tabs couldn’t be restored or saved. This window may lose changes when you quit."
            case .archive: "Couldn’t archive tabs. They’re still open."
            case .history: "Some visits couldn’t be saved to history."
            case .backup:
                "Couldn’t keep Plume’s sealed files out of this device’s backup. Close and open Plume to try again."
            }
        }
    }

    /// The most serious problem of the space on screen.
    private var problem: Problem? {
        let browser = stage.browser
        if browser.tabs.storageFailed { return .tabs }
        guard !browser.space.isPrivate else { return nil }
        if browser.tabs.archiveFailed { return .archive }
        if browser.sessions.history?.missedVisit == true { return .history }
        return leavesBackups ? nil : .backup
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: problem, initial: true) { _, problem in if let problem { shown = problem } }
            .alert(
                "Storage problem",
                isPresented: Binding {
                    shown != nil
                } set: {
                    if !$0 { shown = nil }
                }, presenting: shown
            ) { _ in
                Button("OK", role: .cancel) {}
            } message: {
                Text($0.message)
            }
    }
}
