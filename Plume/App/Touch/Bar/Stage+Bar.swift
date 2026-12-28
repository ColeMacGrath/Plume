import SwiftUI

/// What the bar shows and where each button is.
extension Stage {
    /// The picture and words on the main button.
    struct Label: Equatable {
        /// Its picture, by its system name.
        let symbol: String
        /// The words.
        let text: String
        /// Whether the words are a website’s address, whose end matters most.
        var isSite = false
    }

    /// The words on the main button.
    ///
    /// They follow what letting go, or a tap, would do.
    var label: Label {
        if isSlideArmed, slidesToNewTab { return Label(symbol: "plus", text: String(localized: "New tab")) }
        let tab = isSlideArmed ? slideTarget ?? browser.tab : browser.tab
        if let toast { return Label(symbol: toastSheet == .downloads ? "arrow.down" : "checkmark", text: toast) }
        if browser.closed != nil { return Label(symbol: "arrow.uturn.backward", text: String(localized: "Undo close")) }
        if isPullArmed { return Label(symbol: pullChoice.symbol, text: pullChoice.title) }
        if tab.isBlank { return Label(symbol: "magnifyingglass", text: String(localized: "Search")) }
        if tab.record?.localFile == true { return Label(symbol: "doc.richtext", text: tab.title) }
        if tab.failed, tab.page?.failure != .callEnded {
            return Label(symbol: "exclamationmark", text: String(localized: "Can’t open this site"))
        }
        let symbol =
            tab.isLoading ? "xmark" : tab.isInsecure ? "lock.open.trianglebadge.exclamationmark" : "slider.horizontal.3"
        return Label(symbol: symbol, text: tab.host, isSite: true)
    }

    /// The bar for this moment: which buttons exist and how wide the words are.
    var geometry: BarGeometry {
        var geometry = window
        geometry.hasBack = !isGridOpen && browser.tab.canGoBack
        geometry.hasForward = !isGridOpen && browser.tab.canGoForward
        geometry.wish = labelWidth + 64
        geometry.addressEdge = settings.addressSide?.edge
        return geometry
    }

    /// Whether the main button is the plus under all tabs.
    var isPlus: Bool { isGridOpen && browser.closed == nil && toast == nil && mode != .lift }
    /// Whether the bar is the small address.
    var isPill: Bool {
        isBarHidden && !isStripOpen && card == nil && toast == nil && browser.closed == nil && !isGridOpen
            && pressed == nil && !isPulling
    }

    /// Whether a button can be seen and used.
    ///
    /// - Parameter control: The button.
    /// - Returns: False for Back and Forward without a page to go to.
    func isVisible(_ control: BarControl) -> Bool {
        switch control {
        case .main: true
        case .spaces, .tabs: !isPill
        case .back: !isPill && !isGridShown && browser.tab.canGoBack
        case .forward: !isPill && !isGridShown && browser.tab.canGoForward
        }
    }

    /// Where a button is now.
    ///
    /// - Parameter control: The button.
    /// - Returns: Its place on the stage.
    func frame(_ control: BarControl) -> DropFrame {
        let geometry = geometry, rest = geometry.rest(control), main = geometry.rest(.main),
            away = geometry.away(control)
        if isPill {
            let pill = geometry.pill(width: labelWidth * 0.87 + 34)
            return control == .main ? pill : DropFrame(pill.center.x, pill.center.y, 16, 16)
        }
        if let card {
            return control == .main
                ? geometry.card(height: height(of: card), keyboard: keyboard) : rest.moved(away.dx, away.dy)
        }
        if isGridShown, control == .back || control == .forward {
            // Out of use, they wait behind the middle button, wherever that is.
            let middle = isPlus ? plusCenter(geometry) : main.center
            return DropFrame(middle.x, middle.y, 20, 20)
        }
        var frame = rest
        if control == .main, isPlus {
            let center = plusCenter(geometry)
            frame = DropFrame(center.x, center.y, 56, 56)
        }
        if over == control {
            frame = frame.resized(frame.size.width + 10, frame.size.height + 10)
        } else if isStripOpen, strip?.control == control {
            frame = frame.resized(frame.size.width * 0.94, frame.size.height * 0.94)
            if let lean {
                // The button leans a little toward the finger.
                let dx = lean.x - frame.center.x, dy = lean.y - frame.center.y, distance = max(hypot(dx, dy), 1),
                    amount = min(distance, 160) * 0.04
                frame = frame.moved(dx / distance * amount, dy / distance * amount)
            }
        } else if pressed == control, mode == .waiting {
            frame = frame.resized(frame.size.width + 8, frame.size.height + 8)
        }
        return frame
    }

    /// The same anchor for the plus button and its strip, even while the glass leans toward a finger.
    /// - Parameter geometry: The resting bar for this window.
    /// - Returns: The center of the plus in stage coordinates.
    func plusCenter(_ geometry: BarGeometry) -> CGPoint {
        let main = geometry.rest(.main), side = (main.size.width - 56) / 2
        let x: CGFloat =
            if geometry.rail == nil {
                geometry.isWide ? main.center.x : window.size.width / 2
            } else if geometry.isAddressFull { main.center.x } else {
                main.center.x + (geometry.addressSide == .leading ? -side : side)
            }
        return CGPoint(x: x, y: main.center.y)
    }

    /// The height a card needs.
    ///
    /// - Parameter card: The card on screen.
    /// - Returns: A height in points, before the window limits it.
    func height(of card: StageCard) -> CGFloat {
        switch card {
        case .search: 68 + searchHeight
        case .site, .more, .question, .layout, .size, .pin: cardHeight
        }
    }

    // MARK: Drops of a pull and of the edge

    /// Where one of the three drops of a pull is.
    ///
    /// - Parameter choice: The drop.
    /// - Returns: Its place on the stage.
    func pullFrame(_ choice: PullChoice) -> DropFrame {
        let geometry = paneWindow(of: browser.tab), pane = pane(of: browser.tab)
        let middle =
            pageArea.minX + pane.minX + (geometry.leadingRoom + geometry.size.width - geometry.trailingRoom) / 2
        let start: CGFloat = pane.minY + (geometry.insets.top > 40 && geometry.rail == nil ? 30 : -24)
        let open = min(max(pull / Feel.pullArmed, 0), 1), isChosen = pull > Feel.pullArmed && choice == pullChoice
        let side: CGFloat = isChosen ? 54 : (choice == .reload ? 42 : 38) * max(open, 0.3)
        return DropFrame(middle + CGFloat(choice.rawValue) * 80 * open, start + pull * 0.95, side, side)
    }

    /// Where the drop of an edge swipe is.
    ///
    /// - Parameter edge: The swipe.
    /// - Returns: Its place on the stage.
    func edgeFrame(_ edge: EdgePull) -> DropFrame {
        let travel = -22 + min(edge.travel * 0.62, 76), side: CGFloat = edge.isArmed ? 56 : 46
        return DropFrame(edge.isForward ? window.size.width - travel : travel, edge.y, side, side)
    }

    // MARK: Hiding while reading

    /// Follows the page so the bar shrinks on the way down and comes back on the way up.
    ///
    /// - Parameter motion: One step of the page.
    func scrolled(_ motion: PageMotion) {
        guard !isMac, reveal == nil, touch == nil, card == nil, !isGridShown, pull == 0, !keepsBar else { return }
        if motion.new <= motion.top + 4 { scrollRun = 0; setBarHidden(false); return }
        let step = motion.new - motion.old
        if step * scrollRun < 0 { scrollRun = 0 }
        scrollRun += step
        if scrollRun > Feel.hideAfter { setBarHidden(true) } else if scrollRun < -Feel.hideAfter { setBarHidden(false) }
    }

    /// Makes the bar the small address, or brings it back.
    ///
    /// - Parameter hidden: Whether only the address stays.
    func setBarHidden(_ hidden: Bool) {
        guard isBarHidden != hidden else { return }
        animate(Feel.drop) { isBarHidden = hidden }
    }

    // MARK: Small messages

    /// The transfers of the space on screen.
    ///
    /// Private browsing keeps its own.
    var downloads: DownloadsModel {
        browser.space.isPrivate ? browser.secret?.downloads ?? browser.sessions.downloads : browser.sessions.downloads
    }

    /// Shows a short message in the main button.
    ///
    /// - Parameters:
    ///   - text: A few localized words.
    ///   - sheet: What a tap on the message opens, if anything.
    func say(_ text: String, opening sheet: StageSheet? = nil) {
        toastSheet = sheet
        animate(Feel.drop) {
            toast = text; isBarHidden = false
        }
        AccessibilityNotification.Announcement(text).post()
        Task {
            try? await Task.sleep(for: Feel.toastTime)
            if toast == text { animate(Feel.drop) { toast = nil } }
        }
    }

    /// Grows the main button into a card.
    ///
    /// - Parameter card: The card to show.
    func open(_ card: StageCard) {
        // A question of the page stays until it has an answer.
        guard self.card != .question else { return }
        closeStrip()
        let card = card == .site && browser.tab.isBlank ? .search : card
        thuds += 1
        animate(Feel.drop) {
            self.card = card
            if card == .search { searchHeight = 0 }
            toast = nil
            isBarHidden = false
        }
    }

    /// Turns the card back into the main button.
    func closeCard() {
        guard card != nil, card != .question else { return }
        animate(Feel.drop) { card = nil }
    }

    /// Follows the questions of the page on screen.
    ///
    /// The button that names the site becomes the question.
    ///
    /// - Parameter isAsking: Whether the page waits for an answer.
    func ask(_ isAsking: Bool) {
        if isAsking {
            if isGridShown { closeGrid() }
            closeStrip()
            guard card != .question else { return }
            thuds += 1
            animate(Feel.drop) {
                card = .question; toast = nil; isBarHidden = false
            }
        } else if card == .question {
            animate(Feel.drop) { card = nil }
        }
    }
}
