import SwiftUI

/// A change to an installed Chrome extension that restarts Chromium.
enum ChromeChange {
    case enable
    case disable
    /// Allows scripts that no store has checked.
    case allowScripts
    case stopScripts
    /// Removes the optional access given after installation.
    case takeBack
    case remove

    /// Whether to ask even when no Chromium page would reload.
    var alwaysAsks: Bool {
        switch self {
        case .allowScripts, .remove: true
        case .enable, .disable, .stopScripts, .takeBack: false
        }
    }

    /// Whether the button warns in red, because the change deletes something or gives scripts wide access.
    ///
    /// macOS never lets Return agree to a red button, and Escape still cancels.
    var destructive: Bool { self == .remove || self == .allowScripts }

    /// The question.
    ///
    /// - Parameter name: The extension’s name.
    /// - Returns: A short title that names the extension.
    func title(_ name: String) -> LocalizedStringKey {
        switch self {
        case .enable: "Turn on “\(name)”?"
        case .disable: "Turn off “\(name)”?"
        case .allowScripts: "Let “\(name)” run scripts that nobody has checked?"
        case .stopScripts: "Stop user scripts in “\(name)”?"
        case .takeBack: "Take back the extra access of “\(name)”?"
        case .remove: "Remove “\(name)”?"
        }
    }

    /// The button that agrees.
    var action: LocalizedStringKey {
        switch self {
        case .enable: "Turn On and Reload"
        case .disable: "Turn Off and Reload"
        case .allowScripts: "Allow User Scripts"
        case .stopScripts: "Stop and Reload"
        case .takeBack: "Take Back and Reload"
        case .remove: "Remove"
        }
    }

    /// What happens, before the person agrees.
    var explanation: LocalizedStringKey {
        switch self {
        case .enable, .takeBack: "Open Chromium pages reload now, so finish forms and calls first."
        case .disable: "It keeps what it saved. Open Chromium pages reload now, so finish forms and calls first."
        case .allowScripts:
            "A user script can read and change everything on the sites this extension reaches, including passwords you type and pages where you’re signed in. The Chrome Web Store doesn’t check these scripts. Add only scripts you trust. Open Chromium pages reload now, so finish forms and calls first."
        case .stopScripts:
            "Your scripts stay saved in the extension but no longer run. Open Chromium pages reload now, so finish forms and calls first."
        case .remove:
            "This deletes the extension and everything it saved, in every space. Open Chromium pages reload now, so finish forms and calls first."
        }
    }
}
