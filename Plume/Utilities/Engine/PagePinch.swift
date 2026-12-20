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
    ///   - scale: Current WebKit magnification.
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
