import SwiftUI

#if os(macOS)
    import AppKit

    /// The system's native view, such as the one that draws a web page.
    typealias PlatformView = NSView
    /// The system's native picture.
    typealias PlatformImage = NSImage
    /// The system's native window.
    typealias PlatformWindow = NSWindow

    extension Image {
        /// Shows a native picture.
        init(platform picture: PlatformImage) { self.init(nsImage: picture) }
    }

    extension NSWindow {
        /// Whether a sheet waits for an answer.
        var isAsking: Bool { attachedSheet != nil }
    }
#else
    // plume-allow: WebKit and the picture decoder hand over a UIView, a UIWindow and a UIImage on iPhone and iPad.
    import UIKit

    /// The system's native view, such as the one that draws a web page.
    typealias PlatformView = UIView
    /// The system's native picture.
    typealias PlatformImage = UIImage
    /// The system's native window.
    typealias PlatformWindow = UIWindow

    extension Image {
        /// Shows a native picture.
        init(platform picture: PlatformImage) { self.init(uiImage: picture) }
    }

    extension UIWindow {
        /// Whether something presented over the page waits for an answer.
        var isAsking: Bool { rootViewController?.presentedViewController != nil }
    }

    extension UIView {
        /// Whether this view or any view that contains it is hidden.
        var isHiddenOrHasHiddenAncestor: Bool {
            var view: UIView? = self
            while let current = view {
                if current.isHidden { return true }
                view = current.superview
            }
            return false
        }
    }

    extension UIImage {
        /// Creates a picture that is drawn at a size in points.
        ///
        /// - Parameters:
        ///   - cgImage: The pixels.
        ///   - size: The size in points. Its width decides the scale.
        convenience init(cgImage: CGImage, size: CGSize) {
            let scale = size.width > 0 ? CGFloat(cgImage.width) / size.width : 1
            self.init(cgImage: cgImage, scale: max(1, scale), orientation: .up)
        }

        /// Whether the picture has pixels to draw.
        var isValid: Bool { cgImage != nil || ciImage != nil }
    }
#endif

extension Image {
    /// Creates a SwiftUI image from the system's native picture.
    ///
    /// - Parameter picture: The picture to draw.
    init(picture: PlatformImage) {
        #if os(macOS)
            self.init(nsImage: picture)
        #else
            self.init(uiImage: picture)
        #endif
    }
}

/// The window that receives what the person does now.
///
/// A page may ask for something, or answer, only while the person is looking at it.
enum FrontWindow {
    /// The window with the keyboard focus, absent while Plume is in the background.
    static var current: PlatformWindow? {
        #if os(macOS)
            NSApplication.shared.keyWindow
        #else
            UIApplication.shared.connectedScenes.lazy
                .compactMap { $0 as? UIWindowScene }
                .filter { $0.activationState == .foregroundActive }
                .compactMap(\.keyWindow).first
        #endif
    }

    /// Announces that another window became the one in use.
    static var changed: Notification.Name {
        #if os(macOS)
            NSWindow.didBecomeKeyNotification
        #else
            UIScene.didActivateNotification
        #endif
    }

    /// The window that shows a view.
    ///
    /// - Parameter view: The view of a page.
    /// - Returns: Nil for a view outside every window.
    static func of(_ view: PlatformView) -> PlatformWindow? {
        #if os(macOS)
            // AppKit clears this reference itself, and it is read at once on the main actor.
            unsafe view.window
        #else
            view.window
        #endif
    }

    #if os(iOS)
        /// Whether a view stands in a window on screen, also next to the one that the person is using.
        ///
        /// - Parameter view: The view of a page.
        /// - Returns: False for a page outside every window or in the background.
        static func shows(_ view: PlatformView) -> Bool {
            view.window?.windowScene?.activationState == .foregroundActive
        }
    #endif

    /// Whether a view stands in the window that the person is using.
    ///
    /// - Parameter view: The view of a page.
    /// - Returns: False for a page in another window, outside every window or in the background.
    static func holds(_ view: PlatformView) -> Bool {
        #if os(macOS)
            guard let content = NSApplication.shared.keyWindow?.contentView else { return false }
            return view.isDescendant(of: content)
        #else
            // An iPad can have two windows of Plume in front, so ask the page's own window.
            guard let window = view.window else { return false }
            return window.isKeyWindow && window.windowScene?.activationState == .foregroundActive
        #endif
    }
}
