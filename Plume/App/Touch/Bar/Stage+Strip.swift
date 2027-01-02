import SwiftUI

/// Hold or slide a button: its strip comes out, the item under the finger pops up, letting go does it.
extension Stage {
    /// Where the open strip stands.
    var stripGeometry: StripGeometry? {
        strip.map {
            StripGeometry(
                count: $0.items.count, control: $0.control, bar: geometry, isFar: $0.isFar,
                plus: $0.items.first?.action == .privateTab ? plusCenter(geometry) : nil)
        }
    }

    /// Opens the strip of the button under the finger.
    func openStrip() {
        guard let control = touch?.control else { return }
        touch?.mode = .menu
        openStrip(control, sticky: false)
        updateHover()
    }

    /// Opens the strip of a button.
    func openStrip(_ control: BarControl, sticky: Bool) {
        let items = items(for: control)
        guard !items.isEmpty else { return }
        if control == .main, !isGridOpen { checkClipboard() }
        hover = nil
        strip = Strip(
            control: control, items: items, color: browser.space.color, isFar: opensFar(control), isSticky: sticky)
        thuds += 1
        Task {
            await nextFrame()
            guard strip?.control == control, touch?.isBack != true else { return }
            animate(Feel.drop) {
                isStripOpen = true; isBarHidden = false
            }
        }
    }

    private func opensFar(_ control: BarControl) -> Bool { control == .main && geometry.opensFar }

    /// Takes the strip back into its button.
    ///
    /// A strip that is already on its way keeps going. A second animation would have nothing to move, so it would
    /// end at once and the strip would vanish.
    ///
    /// - Parameter landing: The button that the chosen item flies to.
    func closeStrip(landing: BarControl? = nil) {
        guard let strip, isStripOpen || !strip.isClosing else { return }
        animate(Feel.drop) {
            self.strip?.isSticky = false
            self.strip?.isClosing = true
            self.strip?.landing = landing
            isStripOpen = false
            hover = nil
        } done: { [self] in
            // A quick finger can open the next strip meanwhile. Only the one that closed goes.
            guard self.strip?.isClosing == true else { return }
            // A tab that was carried back can open it again.
            if isStripOpen { self.strip?.isClosing = false } else { self.strip = nil }
        }
    }

    /// Finds the item under the finger.
    func updateHover() {
        guard let touch, touch.mode == .menu, let strip, let geometry = stripGeometry else { return }
        let isAway = hypot(touch.last.x - touch.start.x, touch.last.y - touch.start.y) > 16
        if isAway, !touch.hasMoved { self.touch?.hasMoved = true }
        if !touch.wentOut, geometry.isOut(touch.last) { self.touch?.wentOut = true }
        var under = button(at: touch.last)
        // The main button lies right below the items of Spaces and Tabs. Pulling an item down is the way back, not a visit there.
        if under == .main, strip.control != .main, touch.wentOut, geometry.outward.dy != 0 { under = nil }
        if under == nil || under == strip.control, isAway || touch.hasMoved, isPulledBack(strip, geometry) {
            return putBack()
        }
        // Another button in the same movement: its items take over the strip.
        if isAway || touch.hasMoved, let button = under,
            button != .main || strip.control != .main || over != nil && over != .main
        {
            return reach(button)
        }
        if over != nil { animate(Feel.key) { over = nil } }
        if touch.isBack { bringOut() }
        if startCarry() { return }
        guard isAway else { return setHover(nil) }
        if item(at: touch.last, in: strip, geometry) != nil { self.touch?.chose = true }
    }

    // MARK: Cancel

    /// Whether the finger went against the way the items pop, or back onto the address the strip stands over.
    private func isPulledBack(_ strip: Strip, _ geometry: StripGeometry) -> Bool {
        guard let touch else { return false }
        let start = strip.control == touch.control ? touch.start : nil
        // The strip of an open iPhone Duo stands above the end of the address, not on the way from it.
        if strip.control == .main, geometry.outward.dy == 0, touch.chose, button(at: touch.last) == .main {
            return true
        }
        return geometry.isPulledBack(touch.last, start: start, wentOut: touch.wentOut, isBack: touch.isBack)
    }

    /// The strip goes back into its button.
    ///
    /// Letting go now does nothing, and moving out again brings it back.
    private func putBack() {
        guard touch?.isBack == false else { return }
        touch?.isBack = true
        touch?.chose = true
        thuds += 1
        animate(Feel.drop) {
            hover = nil
            over = nil
            isStripOpen = false
        }
    }

    private func bringOut() {
        touch?.isBack = false
        thuds += 1
        animate(Feel.drop) { isStripOpen = true }
    }

    /// The button at a point, with a little room around it.
    private func button(at point: CGPoint) -> BarControl? {
        guard !isGridShown else { return nil }
        let geometry = geometry
        return BarControl.allCases.first { control in
            guard isVisible(control) else { return false }
            let frame = geometry.rest(control), room: CGFloat = control == .main ? 2 : 9
            return abs(point.x - frame.center.x) < frame.size.width / 2 + room
                && abs(point.y - frame.center.y) < frame.size.height / 2 + room
        }
    }

    private func reach(_ button: BarControl) {
        setHover(nil)
        guard over != button else { return }
        thuds += 1
        if button == .main { checkClipboard() }
        touch?.chose = false
        let items = items(for: button)
        if !items.isEmpty { touch?.wentOut = false; touch?.isBack = false }
        animate(Feel.drop) {
            over = button
            // Back and Forward have no items. The strip that is open stays.
            if !items.isEmpty, strip?.control != button {
                strip = Strip(control: button, items: items, color: browser.space.color, isFar: opensFar(button))
            }
            if !items.isEmpty { isStripOpen = true }
        }
    }

    /// Finds and marks the item for a finger, and whether it was dragged on to what stands behind it.
    ///
    /// - Parameters:
    ///   - point: Where the finger is.
    ///   - strip: The open strip.
    ///   - geometry: Its places.
    /// - Returns: The marked item.
    @discardableResult func item(at point: CGPoint, in strip: Strip, _ geometry: StripGeometry) -> Int? {
        let wasFurther = hover != nil && isFurther
        if wasFurther, geometry.isFurther(point, already: true) { return hover }
        let item = geometry.item(at: point, current: hover)
        let hasMore = item.map { strip.items[$0].hasFurtherAction } == true
        setHover(item, isFurther: hasMore && geometry.isFurther(point, already: false))
        return item
    }

    /// Marks an item and lets the person feel it.
    func setHover(_ item: Int?, isFurther: Bool = false) {
        guard item != hover || item != nil && isFurther != self.isFurther else { return }
        if item != nil { ticks += 1 }
        animate(Feel.key) {
            hover = item
            // A key that goes back in keeps its words.
            if item != nil { self.isFurther = isFurther }
        }
    }

    /// Runs the item under the finger, or closes the strip.
    func endStrip(_ touch: Touch) {
        let button = over
        animate(Feel.drop) { over = nil }
        if let hover { return fire(hover, isFurther: isFurther) }
        // Letting go on a button does what a tap on it does. Spaces and the address keep their items open.
        if let button, button == .tabs || button == .back || button == .forward, button != touch.control {
            closeStrip()
            return tap(button)
        }
        if touch.chose {
            closeStrip()
        } else {
            strip?.isSticky = true
            refreshStrip()
        }
    }

    /// Where an item stands once it popped out.
    func keyFrame(for index: Int, isFurther: Bool = false) -> DropFrame? {
        guard let strip, let geometry = stripGeometry, strip.items.indices.contains(index) else { return nil }
        let item = strip.items[index], words = CGFloat((isFurther ? item.further ?? item : item).title.count) * 7.6 + 30
        return geometry.key(for: index, width: min(max(words, 68), 168), isFurther: isFurther)
    }

    /// Lets go of an item: it flies home and the action starts where it popped.
    ///
    /// - Parameters:
    ///   - index: The item.
    ///   - isFurther: Whether what stands behind it was chosen.
    func fire(_ index: Int, isFurther: Bool = false) {
        guard let strip, strip.items.indices.contains(index), let key = keyFrame(for: index, isFurther: isFurther)
        else { return }
        let item = isFurther ? strip.items[index].further ?? strip.items[index] : strip.items[index]
        let target = landing(of: item, from: strip.control)
        closeStrip(landing: target)
        if let target { fly(item, from: key, to: target, color: item.color ?? strip.glass(of: item)) }
        thuds += 1
        perform(item.action, at: key.center)
    }

    /// The button that an item flies to once it was chosen.
    ///
    /// More has none. The main button becomes the card, so there is nowhere to land.
    ///
    /// - Parameters:
    ///   - item: What was let go.
    ///   - control: The button of its strip.
    /// - Returns: `nil` when the item goes back in with the others.
    func landing(of item: StripItem, from control: BarControl) -> BarControl? {
        guard !reduceMotion else { return nil }
        return switch item.action {
        case .newTab, .privateTab, .close, .closeAll, .tab: .tabs
        case .space: .spaces
        case .more: nil
        case .reload, .share, .copy, .visit: control
        }
    }

    private func fly(_ item: StripItem, from key: DropFrame, to landing: BarControl, color: Color) {
        let flight = Flight(
            frame: DropFrame(key.center.x, key.center.y, 56, 56), symbol: item.symbol,
            letter: item.letter, color: color)
        flying = flight
        Task {
            await nextFrame()
            guard flying?.id == flight.id else { return }
            let home = geometry.rest(landing).center
            animate(Feel.flight) {
                let side: CGFloat = landing == .spaces ? 0 : 22
                flying?.frame = DropFrame(home.x, home.y, side, side)
            } done: { [self] in
                if flying?.id == flight.id { flying = nil }
            }
        }
    }

    /// Does what an item says.
    ///
    /// - Parameters:
    ///   - action: The action.
    ///   - point: Where the next page opens.
    func perform(_ action: StripItem.Action, at point: CGPoint) {
        let tab = browser.tab
        switch action {
        case .reload: reload(from: point)
        case .share: share(tab)
        case .newTab: newTab(from: point)
        case .privateTab: newPrivateTab(from: point)
        case .copy: copyAddress(of: tab)
        case .visit: visitCopiedSite()
        case .more: open(.more)
        case .close: closeTab(tab, from: point)
        case .closeAll: isClosingAll = true
        case .space(let id): if let space = browser.spaces.first(where: { $0.id == id }) { show(space, from: point) }
        case .tab(let id): if let tab = browser.list.first(where: { $0.id == id }) { show(tab, from: point) }
        }
    }

    /// Offers the page’s address to other apps.
    ///
    /// - Parameter tab: The tab.
    func share(_ tab: TouchTab) {
        guard let url = tab.record?.address?.url else { return }
        sheet = .share(url)
    }

    /// Puts a site on the shelf, or takes it off.
    ///
    /// A pinned tab that moved on to another site pins that one too. The first pin stays, also when there is no room.
    ///
    /// - Parameter tab: The tab.
    func togglePin(_ tab: TouchTab) {
        guard tab.canPin, let record = tab.record else { return }
        let isAway = tab.model.isAway(record)
        animate(Feel.page) {
            if isAway { tab.model.pinAnotherSite(tab.id) } else { tab.model.togglePin(tab.id) }
        }
        say(tab.isPinned ? String(localized: "Pinned") : String(localized: "Unpinned"))
    }

    /// Close tab, with Close all tabs behind it when there are several.
    private var closeItem: StripItem {
        StripItem(
            action: .close, title: String(localized: "Close tab"), symbol: "xmark",
            closesAll: browser.list.count > 1)
    }

    /// The items of a button.
    ///
    /// - Parameter control: The button.
    /// - Returns: Nothing for Back and Forward.
    func items(for control: BarControl) -> [StripItem] {
        switch control {
        case .main:
            if isPlus { return [.privateTab] }
            // Only what works now. An item that can do nothing would only take room.
            let tab = browser.tab, hasPage = tab.record?.address != nil
            var items: [StripItem] = []
            if !tab.isBlank {
                items.append(
                    StripItem(action: .reload, title: String(localized: "Reload"), symbol: "arrow.clockwise"))
            }
            if hasPage {
                items.append(
                    StripItem(action: .share, title: String(localized: "Share"), symbol: "square.and.arrow.up"))
                items.append(
                    StripItem(
                        action: .copy, title: String(localized: "Copy address"), symbol: "document.on.document"))
            }
            // In the middle, so the others barely move.
            if hasCopiedSite {
                items.append(
                    StripItem(
                        action: .visit, title: String(localized: "Visit copied site"),
                        symbol: "arrow.right.page.on.clipboard"))
            }
            items.append(StripItem(action: .newTab, title: String(localized: "New tab"), symbol: "plus"))
            items.append(StripItem(action: .more, title: String(localized: "More"), symbol: "ellipsis"))
            if !tab.isBlank {
                items.append(closeItem)
            }
            return items
        case .spaces:
            // The strip has room for six. All of them are in Spaces, one tap further.
            let spaces = browser.spaces, near = spaces.filter { $0.isPrivate || $0.id == browser.space.id }
            let others = spaces.filter { space in !near.contains { $0.id == space.id } }.prefix(6 - near.count)
            return spaces.filter { space in near.contains(space) || others.contains(space) }.map {
                StripItem(
                    action: .space($0.id), title: $0.name,
                    symbol: $0.isPrivate ? "theatermasks.fill" : ($0.icon?.symbol ?? "circle.fill"),
                    letter: $0.isPrivate || $0.icon?.symbol != nil ? nil : $0.letter, color: $0.color)
            }
        case .tabs:
            var items = browser.list.suffix(5).map {
                StripItem(action: .tab($0.id), title: $0.title, symbol: "square.on.square", tab: $0)
            }
            // One start page alone has nothing to close.
            if browser.list.count > 1 || !browser.tab.isBlank {
                items.append(closeItem)
            }
            return items
        case .back, .forward:
            return []
        }
    }
}
