import AppKit
import SwiftUI

/// Lightweight view that configures its host window's transparency and behind-window wallpaper child window.
final class TransparencyObserverView: NSView {
    private var backdrop: SurfaceBackdrop = .busy
    private var isDark = true
    private var reduceTransparency = false
    private weak var configuredWindow: NSWindow?
    private var backdropWindow: NSWindow?
    private var backdropHost: NSHostingView<SurfaceWallpaperView>?
    private var resizeObserver: NSObjectProtocol?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // `NSView.window` is `unowned(unsafe)` in AppKit; only read on the main actor here.
        if let attached = unsafe window {
            configuredWindow = attached
            installResizeObserver(for: attached)
            apply()
        }
    }

    /// Updates the desired backdrop, appearance, and transparency state on the host window.
    func update(backdrop: SurfaceBackdrop, isDark: Bool, reduceTransparency: Bool) {
        self.backdrop = backdrop
        self.isDark = isDark
        self.reduceTransparency = reduceTransparency
        apply()
    }

    /// Restores the host window to opaque and removes any behind-window wallpaper child window.
    func restore() {
        removeResizeObserver()
        detachBackdropWindow()
        guard let target = configuredWindow else { return }
        target.isOpaque = true
        target.backgroundColor = .windowBackgroundColor
        target.invalidateShadow()
    }

    private func apply() {
        // `NSView.window` is `unowned(unsafe)` in AppKit; only read on the main actor here.
        guard let target = (unsafe window) ?? configuredWindow else { return }
        if reduceTransparency {
            detachBackdropWindow()
            target.isOpaque = true
            target.backgroundColor = .windowBackgroundColor
            target.invalidateShadow()
            return
        }

        target.isOpaque = false
        target.backgroundColor = .clear
        target.invalidateShadow()

        if backdrop == .desktop {
            detachBackdropWindow()
        } else {
            ensureBackdropWindow(behind: target)
        }
    }

    private func ensureBackdropWindow(behind parent: NSWindow) {
        let content = SurfaceWallpaperView(backdrop: backdrop, isDark: isDark)
        if let child = backdropWindow, let host = backdropHost {
            host.rootView = content
            if child.frame != parent.frame {
                child.setFrame(parent.frame, display: true)
            }
            if child.parent !== parent {
                parent.addChildWindow(child, ordered: .below)
            }
            return
        }

        let child = NSWindow(
            contentRect: parent.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false)
        child.setAccessibilityLabel("Sample wallpaper")
        child.isOpaque = true
        child.backgroundColor = .black
        child.hasShadow = false
        child.ignoresMouseEvents = true
        child.isReleasedWhenClosed = false
        child.collectionBehavior = [.ignoresCycle]
        let host = NSHostingView(rootView: content)
        host.setAccessibilityLabel("Wallpaper behind the samples")
        host.frame = NSRect(origin: .zero, size: parent.frame.size)
        host.autoresizingMask = [.width, .height]
        child.contentView = host
        parent.addChildWindow(child, ordered: .below)
        backdropWindow = child
        backdropHost = host
    }

    private func detachBackdropWindow() {
        guard let child = backdropWindow else { return }
        if let parent = child.parent {
            parent.removeChildWindow(child)
        }
        child.orderOut(nil)
        child.close()
        backdropWindow = nil
        backdropHost = nil
    }

    private func installResizeObserver(for window: NSWindow) {
        removeResizeObserver()
        resizeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResizeNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let parent = self.configuredWindow, let child = self.backdropWindow else { return }
                child.setFrame(parent.frame, display: true)
            }
        }
    }

    private func removeResizeObserver() {
        if let resizeObserver {
            NotificationCenter.default.removeObserver(resizeObserver)
            self.resizeObserver = nil
        }
    }
}
