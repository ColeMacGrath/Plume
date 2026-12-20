import AppKit

/// Routes one continuous trackpad pinch without crossing between overview and zoom.
struct PagePinch {
    /// A single command for the native document surface.
    enum Change: Equatable {
        /// No visible change.
        case none
        /// A new page magnification centered under the pointer.
        case zoom(CGFloat)
        /// An interactive overview position and whether the fingers lifted.
        case overview(CGFloat, Bool)
    }

    private enum Route { case idle, waiting, zoom, overview }
    private var route = Route.idle
    private var displacement: CGFloat = 0

    /// Locks the route on the first nonzero delta until cancellation or release.
    ///
    /// - Parameters:
    ///   - delta: The magnification change from AppKit.
    ///   - phase: Gesture state for this sample.
    ///   - scale: Current document magnification.
    ///   - allowed: Whether a native overview may start now.
    /// - Returns: The single update to present.
    mutating func change(_ delta: CGFloat, phase: NSEvent.Phase, scale: CGFloat, allowed: Bool) -> Change {
        if phase.contains(.began) {
            route = .waiting
            displacement = 0
        }
        guard route != .idle else { return .none }
        if phase.contains(.cancelled) || !delta.isFinite {
            let cancel = route == .overview
            route = .idle
            return cancel ? .overview(0, true) : .none
        }
        if route == .waiting, delta != 0 {
            route = allowed && scale == 1 && delta < 0 ? .overview : .zoom
        }
        let done = phase.contains(.ended)
        defer { if done { route = .idle } }
        switch route {
        case .overview:
            displacement -= delta
            let progress = min(1, max(0, displacement / 0.35))
            return .overview(progress, done)
        case .zoom where delta != 0:
            return .zoom(min(5, max(1, scale + delta)))
        default: return .none
        }
    }
}

/// Keeps the original surface in charge while the tab grid takes over hit testing.
final class PagePinchSession: NSObject {
    private var route = PagePinch()
    private var monitor: Any?
    private weak var window: NSWindow?
    private weak var owner: PageNavigation?

    /// Cancels the original gesture when its view or window goes away.
    func cancel() {
        let previous = owner
        stop()
        previous?.onOverview?(0, true)
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let window {
            NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: window)
        }
        window = nil
        owner = nil
        monitor = nil
        route = PagePinch()
    }

    @objc private func resigned(_ notification: Notification) { cancel() }

    /// Routes one native pinch sample to overview or page zoom.
    /// - Parameters:
    ///   - delta: The change reported by AppKit.
    ///   - phase: The gesture phase, including cancellation.
    ///   - view: The document beneath the contact.
    ///   - scale: Its current magnification.
    /// - Returns: The new page scale, or nil when the grid owns this gesture or input is blocked.
    func update(_ delta: CGFloat, phase: NSEvent.Phase, in view: NSView & ShieldedPage, scale: CGFloat) -> CGFloat? {
        let page = view.gestureOwner
        if phase.contains(.began), monitor != nil { cancel() }
        switch route.change(delta, phase: phase, scale: scale, allowed: !view.shielded && page?.onOverview != nil) {
        case .none: break
        case .zoom(let value): return view.shielded ? nil : value
        case .overview(let progress, let ended):
            if ended {
                stop()
            } else if monitor == nil, let host = unsafe view.window {
                window = host
                owner = page
                NotificationCenter.default.addObserver(
                    self, selector: #selector(resigned(_:)), name: NSWindow.didResignKeyNotification, object: host)
                monitor = NSEvent.addLocalMonitorForEvents(matching: .magnify) { [weak self, weak view] event in
                    guard let self else { return event }
                    guard let view, let host = self.window, host.isKeyWindow, event.window === host,
                        !event.phase.contains(.began), self.owner?.onOverview != nil, self.owner === view.gestureOwner
                    else {
                        self.cancel()
                        return event
                    }
                    // All Tabs now covers the page. Finish this gesture without sending input to the covered view.
                    _ = self.update(event.magnification, phase: event.phase, in: view, scale: scale)
                    return nil
                }
            }
            page?.onOverview?(progress, ended)
        }
        return nil
    }
}
