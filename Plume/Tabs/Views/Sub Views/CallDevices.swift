import SwiftUI

/// Small symbols for what a call may use, crossed out while WebKit pauses a device.
///
/// ``EndCallButton`` speaks the same facts, so VoiceOver skips the symbols.
struct CallDevices: View {
    /// The calling document.
    let call: PageNavigation

    var body: some View {
        HStack(spacing: Theme.compact) {
            if call.microphoneAccess { Image(systemName: call.microphonePaused ? "mic.slash.fill" : "mic.fill") }
            if call.cameraAccess { Image(systemName: call.cameraPaused ? "video.slash.fill" : "video.fill") }
            if call.screenAccess { Image(systemName: "rectangle.on.rectangle") }
        }
        .font(.caption)
        .accessibilityHidden(true)
    }

    /// Names the same devices for help and VoiceOver.
    ///
    /// - Parameter call: The calling document.
    /// - Returns: A localized list such as “Microphone and Camera (paused)”.
    static func names(_ call: PageNavigation) -> String {
        var names: [String] = []
        if call.microphoneAccess {
            names.append(
                call.microphonePaused ? String(localized: "Microphone (paused)") : String(localized: "Microphone"))
        }
        if call.cameraAccess {
            names.append(call.cameraPaused ? String(localized: "Camera (paused)") : String(localized: "Camera"))
        }
        if call.screenAccess { names.append(String(localized: "Screen")) }
        return names.formatted(.list(type: .and))
    }
}
