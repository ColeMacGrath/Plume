import SwiftUI

/// Keeps extension activation out of sidebar and shelf transitions.
struct ExtensionActivity: ViewModifier {
    /// The ordinary space, absent for temporary windows.
    let host: ExtensionHost?
    /// The displayed document.
    let page: PageNavigation?
    /// Whether this browser window owns keyboard focus.
    let active: Bool
    /// Whether the current content has settled.
    let ready: Bool
    /// The sidebar's fixed state, used to restart the quiet interval.
    let fixed: Bool
    /// The temporary sidebar's visibility.
    let floating: Bool

    private struct Selection: Equatable {
        let page: ObjectIdentifier?
        let active: Bool
        let ready: Bool
        let fixed: Bool
        let floating: Bool
    }

    func body(content: Content) -> some View {
        let key = Selection(
            page: page.map(ObjectIdentifier.init), active: active, ready: ready,
            fixed: fixed, floating: floating)
        content
            .task(id: active ? host.map(ObjectIdentifier.init) : nil) {
                if active { await host?.revalidate() }
            }
            .task(id: key) {
                guard let host else { return }
                page?.extensionFocus?(active)
                guard page?.engine == .webKit, active, ready, !floating, host.states.values.contains(.waiting) else {
                    return
                }
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                await host.resume()
            }
    }
}
