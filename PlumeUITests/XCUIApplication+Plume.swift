import CoreGraphics
import XCUIAutomation

extension XCUIApplication {
    /// Creates Plume Debug, ready to launch without the windows of an earlier run.
    ///
    /// Every UI test starts from here. Xcode 27.3 only connects the test runner to the window system when it records the
    /// screen, and Plume turns that off because other windows are private. Without a connection, the first click or
    /// picture stops the runner with `CGS_REQUIRE_INIT`. Asking for the main display connects it. When the tests pass
    /// without that line, it can go.
    ///
    /// - Parameter appearance: Light or dark, or `nil` to follow the Mac.
    /// - Returns: The app, not launched yet.
    static func freshPlume(in appearance: Appearance? = nil) -> XCUIApplication {
        _ = CGMainDisplayID()
        let app = XCUIApplication()
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES"] + (appearance?.launchArguments ?? [])
        return app
    }

    /// Returns whether an accessibility finding is only about the container SwiftUI puts around everything in a window.
    ///
    /// Every SwiftUI window on the Mac has that group, as large as the window itself and without a name. Plume can't
    /// name it, and VoiceOver reads what is inside. The audit reports it on every screen, seen with macOS 27.3. Anything
    /// smaller than the window, or with another problem, still counts. Try without this after each macOS update: when the
    /// audit passes, the system has given the group a name and this can go.
    ///
    /// - Parameter issue: A finding from `performAccessibilityAudit(for:_:)`.
    /// - Returns: `true` when the finding can be ignored.
    func isSystemContainer(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        guard issue.auditType == .sufficientElementDescription, let element = issue.element else { return false }
        return element.elementType == .group && windows.allElementsBoundByIndex.contains { $0.frame == element.frame }
    }
}
