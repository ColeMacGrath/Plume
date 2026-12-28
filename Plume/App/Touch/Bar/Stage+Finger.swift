import SwiftUI

/// One touch on the bar, from down to up.
extension Stage {
    /// The finger moved, or came down.
    func fingerMoved(_ control: BarControl, start: CGPoint, to point: CGPoint, velocity: CGSize) {
        guard var touch, touch.control == control, touch.start == start else { return fingerDown(control, at: start) }
        touch.last = point
        touch.velocity = velocity
        self.touch = touch
        let dx = point.x - start.x, dy = point.y - start.y
        switch touch.mode {
        case .waiting where hypot(dx, dy) > Feel.slop: decide(dx: dx, dy: dy)
        case .menu: updateHover()
        case .slide: moveSlide(dx)
        case .lift: moveLift()
        case .carry: moveCarry()
        default: break
        }
    }

    private func fingerDown(_ control: BarControl, at point: CGPoint) {
        holding?.cancel()
        if strip?.isSticky == true || card != nil {
            closeStrip()
            closeCard()
            touch = Touch(control: control, start: point, last: point, mode: .spent)
            return
        }
        finishReveal()
        finishSlide()
        let main = frame(.main)
        // The site's symbol stands before its name, and both are in the middle of a wide button.
        let words = max((main.size.width - labelWidth - 27) / 2, 14),
            along = point.x - main.center.x + main.size.width / 2
        let onIcon = control == .main && !isPill && !isPlus && (words - 14...words + 32).contains(along)
        // The small address opens under the finger, and the same touch can go on to everything else.
        let wasPill = isPill
        // The pages on both sides get ready while the finger is still deciding.
        if control == .main, !isGridOpen { beside = (neighbor(-1), neighbor(1)) }
        animate(Feel.key) {
            touch = Touch(control: control, start: point, last: point, onIcon: onIcon, wasPill: wasPill)
        }
        if wasPill { keepsBar = true; scrollRun = 0; setBarHidden(false) }
        guard canOpenStrip(control) else { return }
        // The answer is there before the hold ends.
        if control == .main, !isGridOpen { checkClipboard() }
        holding = Task {
            try? await Task.sleep(for: Feel.hold)
            if !Task.isCancelled, touch?.mode == .waiting, touch?.start == point { openStrip() }
        }
    }

    private func canOpenStrip(_ control: BarControl) -> Bool {
        switch control {
        case .spaces: true
        case .main: !isGridOpen || isPlus
        case .tabs: !isGridOpen
        case .back, .forward: false
        }
    }

    private func decide(dx: CGFloat, dy: CGFloat) {
        guard let control = touch?.control else { return }
        holding?.cancel()
        if control == .main, !isGridOpen {
            if abs(dx) > abs(dy) { startSlide(); return }
            if -dy > abs(dx) { startLift(); return }
        }
        if canOpenStrip(control) { openStrip() } else { touch?.mode = .spent }
    }

    /// The finger left the bar.
    ///
    /// - Parameters:
    ///   - control: The button it came down on.
    ///   - held: How long it was down.
    func fingerUp(_ control: BarControl, held: TimeInterval) {
        holding?.cancel()
        // On a busy device the finger can leave before the timer of the hold runs. It was a hold all the same.
        if touch?.control == control, touch?.mode == .waiting, .seconds(held) >= Feel.hold, canOpenStrip(control) {
            openStrip()
        }
        guard let touch, touch.control == control else { return }
        let tapped = touch.mode == .waiting && !touch.wasPill
        // All tabs opens in one change with the finger leaving, so every drop moves only once.
        if touch.mode == .lift { self.touch = nil }
        switch touch.mode {
        case .slide: endSlide(touch)
        case .lift: endLift(touch)
        case .menu: endStrip(touch)
        case .carry: endCarry()
        case .waiting, .spent: break
        }
        animate(Feel.drop) { self.touch = nil }
        if touch.mode != .slide { beside = (nil, nil) }
        if tapped { tap(control, onIcon: touch.onIcon) }
    }

    /// The system took the touch, for a call or a system gesture.
    func fingerLost() {
        holding?.cancel()
        guard let touch else { return }
        animate(Feel.drop) {
            self.touch = nil
            slide = 0
            isSlideArmed = false
            carry = nil
        }
        beside = (nil, nil)
        if touch.mode == .lift { closeGrid() }
        if touch.mode == .menu { over = nil; closeStrip() }
    }

    /// A quick touch, or the same thing from VoiceOver and the keyboard.
    func tap(_ control: BarControl, onIcon: Bool = false) {
        let point = frame(control).center
        switch control {
        case .back: thuds += 1; goBack(from: point)
        case .forward: thuds += 1; goForward(from: point)
        case .spaces: openStrip(.spaces, sticky: true)
        case .tabs: tapTabs(at: point)
        case .main:
            if browser.closed != nil {
                undoClose(from: point)
            } else if toast != nil, let toastSheet {
                toast = nil; sheet = toastSheet
            } else if isBarHidden {
                setBarHidden(false)
            } else if isGridOpen {
                newTab(from: point)
            } else if onIcon, !browser.tab.isBlank {
                if browser.tab.isLoading { browser.tab.stop(); say(String(localized: "Stopped")) } else { open(.site) }
            } else {
                open(.search)
            }
        }
    }

    // MARK: Swipe the main button to the next tab

    /// The tab a swipe would open.
    ///
    /// Past the last one there is a new tab.
    var slideTarget: TouchTab? {
        slideDirection == 0 ? nil : slideDirection < 0 ? beside.after : beside.before
    }

    /// Whether the swipe goes past the last tab.
    var slidesToNewTab: Bool { slideDirection < 0 && beside.after == nil }

    /// The next tab in one direction.
    ///
    /// Two tabs on screen together count as one.
    private func neighbor(_ step: Int) -> TouchTab? {
        let tabs = browser.list, pair = browser.pair
        var index = browser.index + step
        while tabs.indices.contains(index) {
            if pair?.contains(tabs[index]) != true { return tabs[index] }
            index += step
        }
        return nil
    }

    private func startSlide() {
        touch?.mode = .slide
        toast = nil
    }

    private func moveSlide(_ dx: CGFloat) {
        let isPossible = dx < 0 || beside.before != nil, width = window.size.width
        slide = isPossible ? min(max(dx * 1.7, -width), width) : dx * 0.22
        let isArmed = isPossible && abs(slide) > slideDistance
        if isArmed != isSlideArmed {
            isSlideArmed = isArmed
            if isArmed { ticks += 1 }
        }
    }

    /// How far a page has to move to change tabs.
    ///
    /// It has a limit, so wide screens don't need a long swipe.
    private var slideDistance: CGFloat { min(window.size.width * 0.3, 130) }

    private func endSlide(_ touch: Touch) {
        let width = window.size.width, isPossible = slide < 0 || beside.before != nil
        let isFast = abs(touch.velocity.width) > 420 && touch.velocity.width * slide > 0
        guard isPossible, abs(slide) > slideDistance || isFast else {
            return animate(Feel.page) {
                slide = 0; isSlideArmed = false
            } done: { [self] in
                if self.touch == nil, slide == 0 { beside = (nil, nil) }
            }
        }
        isSlideArmed = true
        thuds += 1
        animate(Feel.page) {
            slide = (slide < 0 ? -1 : 1) * (width + Self.pageGap)
        } done: { [self] in
            finishSlide()
        }
    }

    /// The gap between two pages in a swipe.
    static let pageGap: CGFloat = 16

    /// Makes the tab that slid in the current one.
    ///
    /// Its page is already in place, so nothing moves.
    func finishSlide() {
        guard slide != 0 else { return }
        if abs(slide) >= window.size.width {
            if let target = slideTarget { browser.select(target) } else if slidesToNewTab { browser.addTab() }
        }
        slide = 0
        beside = (nil, nil)
        isSlideArmed = false
        scrollRun = 0
    }
}
