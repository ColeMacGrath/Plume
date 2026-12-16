import AppKit
import ScreenCaptureKit

/// Takes pictures of Lab's own window, exactly as it is on the screen.
///
/// macOS allows an app to do this with its own windows without asking. It never sees anything else of the Mac: what is behind a see-through window is missing.
enum LabCamera {
    /// Takes a picture of the window, with every pixel of the display.
    ///
    /// - Returns: The picture, or `nil` when there is no window.
    /// - Throws: A ScreenCaptureKit error when the window list or screenshot cannot be captured.
    static func picture() async throws -> CGImage? {
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) else { return nil }
        let content = try await SCShareableContent.currentProcess
        guard let target = content.windows.first(where: { Int($0.windowID) == window.windowNumber }) else { return nil }
        let configuration = SCStreamConfiguration()
        configuration.width = Int(window.frame.width * window.backingScaleFactor)
        configuration.height = Int(window.frame.height * window.backingScaleFactor)
        configuration.showsCursor = false
        configuration.ignoreShadowsSingleWindow = true
        return try await SCScreenshotManager.captureImage(
            contentFilter: SCContentFilter(desktopIndependentWindow: target), configuration: configuration)
    }

    /// Prints a picture of the window as one line: `PICTURE`, its name, and the PNG as Base64.
    ///
    /// Lab writes no file this way. It's only for the made-up pages here, which are never private.
    static func show(_ name: String) async {
        // `stdout` is a global variable from C, which Swift can't prove safe. Only the main actor uses it here.
        defer { unsafe fflush(stdout) }
        do {
            let image = try await picture().map(NSBitmapImageRep.init(cgImage:))
            guard let data = image?.representation(using: .png, properties: [:]) else {
                return print("\(name): no picture of the window")
            }
            print("PICTURE \(name) \(data.base64EncodedString())")
        } catch {
            print("\(name): \(error)")
        }
    }
}
