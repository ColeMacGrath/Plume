import AppKit
import Observation

/// Follows two fingers that pull a page down past its top, which loads it again.
///
/// AppKit has `NSRefreshController` for this since macOS 27, but only for an `NSScrollView`. Neither engine shows a page
/// in one. The page keeps every event, so its own scrolling never changes.
@Observable final class PagePull {
    /// How far the drop came out, where 1 is far enough to load the page again.
    private(set) var distance: CGFloat = 0
    /// Whether letting go now loads the page again.
    var isArmed: Bool { distance >= 1 }
    /// Loads the page again.
    ///
    /// Nothing follows the fingers without it.
    @ObservationIgnored var reload: (() -> Void)?

    /// The fingers travel this many points before the page loads again.
    private static let reach: CGFloat = 140
    /// A shorter gesture is a flick to the top, never a wish to load the page again.
    private static let shortest: TimeInterval = 0.25
    /// The first points decide between pulling and any other scrolling.
    private static let slop: CGFloat = 4

    private enum Route { case idle, undecided, asking, pulling, refused }
    @ObservationIgnored private var route = Route.idle
    @ObservationIgnored private var travel = CGSize.zero
    @ObservationIgnored private var began: TimeInterval = 0
    @ObservationIgnored private var question = 0

    /// Follows one trackpad or Magic Mouse event.
    ///
    /// A plain wheel never pulls.
    ///
    /// - Parameter event: The scroll event that the page also gets.
    /// - Returns: The number of a question for the page, when it must first say whether it stands at its top.
    func follow(_ event: NSEvent) -> Int? {
        guard event.hasPreciseScrollingDeltas,
            event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift])
        else { cancel(); return nil }
        return move(
            by: CGSize(width: event.scrollingDeltaX, height: event.scrollingDeltaY), phase: event.phase,
            at: event.timestamp)
    }

    /// Follows one step of a gesture.
    ///
    /// - Parameters:
    ///   - delta: The step, positive toward the top of the page.
    ///   - phase: Where the gesture is. Coasting has none and does nothing.
    ///   - time: When it happened, in seconds.
    /// - Returns: The number of a question for the page, asked once in a gesture that goes down.
    func move(by delta: CGSize, phase: NSEvent.Phase, at time: TimeInterval) -> Int? {
        if phase.contains(.began) {
            cancel()
            guard reload != nil else { return nil }
            route = .undecided
            began = time
        }
        guard route != .idle else { return nil }
        if phase.contains(.cancelled) { cancel(); return nil }
        if phase.contains(.ended) {
            let loads = route == .pulling && isArmed && time - began >= Self.shortest
            cancel()
            if loads { reload?() }
            return nil
        }
        switch route {
        case .undecided:
            travel.width += delta.width
            travel.height += delta.height
            guard max(abs(travel.width), abs(travel.height)) >= Self.slop else { return nil }
            guard travel.height > abs(travel.width) * 2 else { route = .refused; return nil }
            route = .asking
            question &+= 1
            return question
        case .pulling:
            travel.height += delta.height
            distance = min(max(travel.height / Self.reach, 0), 1.2)
        case .idle, .asking, .refused: break
        }
        return nil
    }

    /// Takes the page’s answer, unless the fingers are already gone.
    ///
    /// - Parameters:
    ///   - isAtTop: Whether the page stands at its top and leaves this scrolling to Plume.
    ///   - number: The question it answers.
    func answer(_ isAtTop: Bool, to number: Int) {
        guard route == .asking, number == question else { return }
        route = isAtTop ? .pulling : .refused
        travel = .zero
    }

    /// Puts the drop away without loading anything.
    func cancel() {
        guard route != .idle else { return }
        route = .idle
        travel = .zero
        if distance != 0 { distance = 0 }
    }

    /// Asks a page whether everything under the pointer stands at its top, and whether it uses the wheel itself.
    ///
    /// The place comes as a part of the window from 0 to 1. A map or an editor that scrolls by itself cancels the wheel.
    /// An embedded website keeps its scrolling to itself, so nothing pulls there. The page can fake the answer and only
    /// gains that a person can or can’t load it again this way. `PullScript.h` holds the same function for Chromium.
    static let script = """
        (x, y, send) => {
            const atTop = () => {
                const left = x * innerWidth, down = y * innerHeight;
                let item = document.elementFromPoint(left, down);
                for (let depth = 0; depth < 16 && item?.shadowRoot; ++depth) {
                    const inner = item.shadowRoot.elementFromPoint(left, down);
                    if (!inner || inner === item) break;
                    item = inner;
                }
                if (!item || /^(iframe|frame|object|embed)$/i.test(item.tagName)) return false;
                for (let node = item; node; node = node.assignedSlot ?? node.parentElement ?? node.getRootNode().host) {
                    const hidden = node.scrollHeight - node.clientHeight;
                    if (hidden < 2) continue;
                    const style = getComputedStyle(node), root = node === document.scrollingElement;
                    if (!root && !/auto|scroll/.test(style.overflowY)) continue;
                    // A chat that starts at its end counts backward from there.
                    const first = !root && style.flexDirection === 'column-reverse' ? -hidden : 0;
                    if (node.scrollTop > first + 1) return false;
                }
                return true;
            };
            if (!atTop()) return void send(false);
            const heard = event => {
                clearTimeout(timer);
                // The page is done with the event by then.
                setTimeout(() => send(!event.defaultPrevented && atTop()));
            };
            // Without a listener of its own the page may never get the event.
            const timer = setTimeout(() => {
                removeEventListener('wheel', heard, true);
                send(atTop());
            }, 80);
            addEventListener('wheel', heard, {capture: true, once: true, passive: true});
        }
        """
}

extension ShieldedPage {
    /// Whether a person can use the document now, with nothing of Plume or the website in front of it.
    var acceptsPull: Bool {
        guard !shielded, !isHiddenOrHasHiddenAncestor, let owner = gestureOwner else { return false }
        return !owner.previewOnly && !owner.showingScripts && owner.failure == nil && owner.exitWebsite == nil
            && owner.panels.question == nil && owner.panels.popup == nil && !owner.video.presenting
    }
}
