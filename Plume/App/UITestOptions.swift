#if DEBUG
    import AppKit

    /// What a UI test can ask of Plume Debug with launch arguments.
    ///
    /// None of it is in the app for daily use.
    enum UITestOptions {
        /// Opens every window light or dark when a test asks for it with `-uitest-appearance light` or `dark`.
        ///
        /// Only this app changes. Apple's `XCUIDevice` can do it too, but it switches the whole Mac, which would stay that way
        /// after a test that stops halfway. Without the argument, or with another word, Plume follows the Mac as always.
        static func applyAppearance() {
            switch UserDefaults.standard.string(forKey: "uitest-appearance") {
            case "light": NSApplication.shared.appearance = NSAppearance(named: .aqua)
            case "dark": NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
            default: break
            }
        }
    }
#endif
