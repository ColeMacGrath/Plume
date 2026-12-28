import Observation
// plume-allow: iOS delivers Home Screen quick actions only to a scene delegate. SwiftUI owns every view.
import UIKit

/// Installs the Home Screen action receiver for each SwiftUI browser window.
final class HomeActionDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication, configurationForConnecting session: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        if session.role == .windowApplication { configuration.delegateClass = HomeActions.self }
        return configuration
    }
}

/// Receives only fixed Home Screen commands for the scene selected by iOS.
@Observable final class HomeActions: NSObject, UIWindowSceneDelegate {
    /// The most recent selection, consumed once the window is active and its tabs are ready.
    private(set) var pending: HomeAction?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        if let item = options.shortcutItem { receive(item.type) }
    }

    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem) async
        -> Bool
    {
        receive(shortcutItem.type)
    }

    /// Accepts a known action without reading any shortcut payload or URL.
    /// - Parameter type: The item type supplied by iOS.
    /// - Returns: Whether the window accepted the selection.
    @discardableResult func receive(_ type: String) -> Bool {
        guard let action = HomeAction(rawValue: type) else { return false }
        pending = action
        return true
    }

    /// Takes the pending action so a later activation cannot repeat it.
    /// - Returns: The selection, or nil for an ordinary launch.
    func take() -> HomeAction? {
        defer { pending = nil }
        return pending
    }
}
