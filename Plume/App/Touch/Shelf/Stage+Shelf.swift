import SwiftUI

/// One touch on the shelf: tap opens, slide chooses, hold still edits, hold and drag moves, drag off removes, pull down cancels.
extension Stage {
    /// The pinned sites in their saved order.
    var pins: [ShelfPin] {
        let tabs = browser.tabs
        return tabs.session.tabs.prefix(while: \.pinned).compactMap { tab in
            guard let site = tab.savedAddress?.authority ?? tab.address?.authority else { return nil }
            let badge = tabs.decoration(for: tab.id)
            return ShelfPin(
                id: tab.id, title: tab.pinCaption ?? badge.title, site: site, image: tabs.pinImage(for: tab),
                open: tab.state != .closed, editable: tabs.canEdit(tab))
        }
    }

    /// The pinned sites in their saved order, without their names and pictures.
    private var pinIDs: [UUID] {
        browser.tabs.session.tabs.prefix(while: \.pinned).filter { $0.savedAddress ?? $0.address != nil }.map(\.id)
    }

    /// The shelf in use, with every site of its page in its place.
    var restLayout: TouchShelfLayout { TouchShelf.layout(pinIDs, at: shelf.place, held: nil, page: shelf.page) }

    /// Shows another page of the shelf.
    ///
    /// - Parameter step: One forward, or minus one back.
    /// - Returns: False at the first or last page.
    @discardableResult func turnShelf(by step: Int) -> Bool {
        let rest = restLayout, next = rest.page + step
        guard step != 0, (0..<rest.pages).contains(next) else { return false }
        ticks += 1
        // The direction first, so the page that leaves goes the right way too.
        shelf.turnsForward = step > 0
        animate(Feel.page) { shelf.page = next }
        return true
    }

    /// Turns the page while a moved site rests at the side of the shelf.
    private func turnAtSide(_ held: TouchShelf.Held, rest: TouchShelfLayout) {
        var step = 0
        if held.mode == .moving, held.point.x < rest.plate.minX + Feel.shelfSide { step = -1 }
        if held.mode == .moving, held.point.x > rest.plate.maxX - Feel.shelfSide { step = 1 }
        guard rest.pages > 1, (0..<rest.pages).contains(rest.page + step), step != 0 else {
            shelf.turning?.cancel()
            shelf.turning = nil
            return
        }
        guard shelf.turning == nil else { return }
        shelf.turning = Task {
            while !Task.isCancelled {
                do { try await Task.sleep(for: Feel.shelfTurn) } catch { return }
                guard shelf.held?.mode == .moving, turnShelf(by: step) else { return }
                let rest = restLayout
                shelf.held?.slot = rest.before + (step > 0 ? 0 : max(0, rest.pins.count - 1))
            }
        }
    }

    /// Follows the finger on the shelf.
    ///
    /// - Parameter finger: Where it is and where it came down.
    func shelfMoved(_ finger: Finger) {
        guard var held = shelf.held else { return shelfDown(finger) }
        let before = held, rest = restLayout
        held.point = finger.location
        let dx = finger.location.x - held.start.x, dy = finger.location.y - held.start.y
        if held.mode == .back, held.point.y < held.backLine - Feel.backSlack {
            held.mode = .popped
            if held.wasEditing { held.isEditing = true; held.hasMoved = false }
        } else if held.mode != .back, !held.hasMoved, hypot(dx, dy) > (held.isEditing ? Feel.editPullBack : Feel.slop) {
            shelf.holding?.cancel()
            held.hasMoved = true
            let wasHeld = held.isEditing
            held.wasEditing = wasHeld && dy > abs(dx)
            held.isEditing = false
            if held.wasEditing {
                held.mode = .back
                held.backLine = held.start.y + Feel.editPullBack
            } else if wasHeld, pins.first(where: { $0.id == held.pin })?.editable == true {
                held.mode = .moving
                held.slot = pins.firstIndex { $0.id == held.pin }
            }
        }
        // Each limit has a smaller one for the way back, so an unsteady finger doesn't switch between both.
        let away = rest.distance(to: held.point)
        // Only a site that already left the shelf can go to an edge, so pulling down from the pop still cancels.
        switch held.mode {
        case .lifted, .removing, .moving, .splitting:
            var current: PaneSide?
            if case .splitting(let side) = held.mode { current = side }
            if away > Feel.shelfLift, let side = shelfSide(at: held.point, current: current) {
                held.mode = .splitting(side)
            } else if current != nil {
                held.mode = away > Feel.shelfRemove ? .removing : held.slot == nil ? .lifted : .moving
            }
        case .popped, .back: break
        }
        var isSplitting = false
        if case .splitting = held.mode { isSplitting = true }
        // Sites pop up, so down is the way back.
        if held.mode != .back, held.mode != .removing, !isSplitting, held.hasMoved, held.point.y > rest.plate.maxY + 10
        {
            held.mode = .back
            held.wasEditing = false
            held.backLine = rest.plate.maxY + 10
        }
        if held.mode == .popped, away > Feel.shelfLift { held.mode = .lifted }
        if held.mode == .lifted, away > Feel.shelfRemove { held.mode = .removing }
        if held.mode == .moving, away > Feel.shelfRemove { held.mode = .removing }
        if held.mode == .removing, away < Feel.shelfRemove - 24 { held.mode = held.slot == nil ? .lifted : .moving }
        if held.mode == .moving, let near = rest.pin(at: held.point, current: nil) {
            held.slot = rest.pins.firstIndex(of: near).map { $0 + rest.before }
        }
        turnAtSide(held, rest: rest)
        if held.mode == .lifted, away < Feel.shelfLift - 14 { held.mode = .popped }
        if held.mode == .popped, held.hasMoved, let pin = rest.pin(at: held.point, current: held.pin) { held.pin = pin }
        if held.mode != before.mode {
            thuds += 1
            animate(Feel.drop) { shelf.held = held }
        } else if held.pin != before.pin || held.slot != before.slot || held.isEditing != before.isEditing {
            ticks += 1
            animate(Feel.key) { shelf.held = held }
        } else {
            animate(Feel.follow) { shelf.held = held }
        }
    }

    private func shelfDown(_ finger: Finger) {
        guard card == nil, !isStripOpen, !isGridShown, let pin = restLayout.pin(at: finger.start, current: nil) else {
            return
        }
        finishReveal()
        ticks += 1
        animate(Feel.key) { shelf.held = TouchShelf.Held(pin: pin, start: finger.start, point: finger.location) }
        shelf.holding?.cancel()
        shelf.holding = Task {
            try? await Task.sleep(for: Feel.edit)
            guard !Task.isCancelled, shelf.held?.hasMoved == false else { return }
            thuds += 1
            animate(Feel.key) { shelf.held?.isEditing = true }
        }
    }

    /// The finger left the shelf.
    ///
    /// - Parameter finger: The finger, as it left.
    func shelfUp(_ finger: Finger) {
        shelf.holding?.cancel()
        shelf.turning?.cancel()
        shelf.turning = nil
        guard let held = shelf.held, let pin = pins.first(where: { $0.id == held.pin }) else { return shelfLost() }
        // A quick push sideways turns the page. A slower slide chooses the site under the finger, as with one page.
        if held.mode == .popped, held.hasMoved, restLayout.pages > 1, abs(finger.push) > Feel.shelfPush,
            abs(finger.location.x - finger.start.x) > 2 * abs(finger.location.y - finger.start.y)
        {
            shelfLost()
            turnShelf(by: finger.push < 0 ? 1 : -1)
            return
        }
        let center = shelfKey(held).center
        switch held.mode {
        case .removing: removePin(pin, at: center)
        case .splitting(let side):
            // The site stays on the shelf. Its page opens on the half.
            shelfLost()
            put(browser.handle(pin.id), on: side, from: center)
        case .lifted, .back: shelfLost()
        case .moving:
            let others = pins.filter { $0.id != held.pin }
            let next = held.slot.flatMap { others.indices.contains($0) ? others[$0].id : nil }
            thuds += 1
            animate(Feel.drop) {
                browser.tabs.move(held.pin, before: next, pinned: true)
                shelf.held = nil
            }
        case .popped where held.isEditing: editPin(pin)
        // On a busy device the finger can leave before the timer of the hold runs. It was a hold all the same.
        case .popped where !held.hasMoved && .seconds(finger.held) >= Feel.edit: editPin(pin)
        case .popped:
            shelfLost()
            thuds += 1
            openPin(pin, from: center)
        }
    }

    /// Everything goes back to its place.
    func shelfLost() {
        shelf.holding?.cancel()
        shelf.turning?.cancel()
        shelf.turning = nil
        animate(Feel.drop) { shelf.held = nil }
    }

    /// Opens a pinned site.
    ///
    /// - Parameters:
    ///   - pin: The site.
    ///   - center: Where the circle opens.
    func openPin(_ pin: ShelfPin, from center: CGPoint? = nil) {
        openPin(pin.id, from: center ?? restLayout.center(of: pin.id) ?? pageCenter)
    }

    /// Moves a pinned site one place, for people who don’t drag.
    ///
    /// - Parameters:
    ///   - pin: The site.
    ///   - step: One to the right, or minus one to the left.
    func movePin(_ pin: ShelfPin, by step: Int) {
        var others = pins.map(\.id)
        guard let index = others.firstIndex(of: pin.id), others.indices.contains(index + step) else { return }
        others.remove(at: index)
        let next = others.indices.contains(index + step) ? others[index + step] : nil
        animate(Feel.drop) { browser.tabs.move(pin.id, before: next, pinned: true) }
        // Follow it to the page before or after.
        if !restLayout.pins.contains(pin.id) { turnShelf(by: step) }
    }

    /// Opens the card of a pinned site, unless this window can’t save a change to it.
    func editPin(_ pin: ShelfPin) {
        guard pin.editable else { return shelfLost() }
        open(.pin(pin.id))
        shelfLost()
    }

    /// The site becomes a small cloud where it was let go.
    func removePin(_ pin: ShelfPin, at center: CGPoint? = nil) {
        let center = center ?? restLayout.center(of: pin.id) ?? pageCenter
        thuds += 1
        // The drop is gone at once. Only the others move.
        shelf.farewell = ShelfFarewell(pin: pin, center: center, start: .now)
        if shelf.held?.mode == .removing {
            browser.tabs.togglePin(pin.id)
            shelf.held = nil
        } else {
            shelf.held = nil
            animate(Feel.drop) { browser.tabs.togglePin(pin.id) }
        }
    }

    private var pageCenter: CGPoint { CGPoint(x: pageArea.midX, y: pageArea.midY) }

    /// The place of the popped, lifted or leaving site.
    func shelfKey(_ held: TouchShelf.Held) -> DropFrame {
        let area = pageArea, rest = restLayout
        switch held.mode {
        case .popped, .back:
            let words = held.isEditing ? String(localized: "Edit") : pins.first { $0.id == held.pin }?.name ?? ""
            let width = min(max(CGFloat(words.count) * 7.6 + 34, 76), 210),
                slot = rest.center(of: held.pin) ?? CGPoint(x: rest.plate.midX, y: rest.plate.midY)
            return DropFrame(
                min(max(slot.x, area.minX + width / 2 + 8), area.maxX - width / 2 - 8),
                slot.y - shelf.place.metrics.side / 2 - 46, width, 76, corner: 26)
        case .lifted, .moving, .removing, .splitting:
            // Above the finger, so it can be seen, and never outside the page.
            let side: CGFloat = held.mode == .lifted || held.mode == .moving ? 72 : 88
            let x = min(max(held.point.x, area.minX + side / 2 + 8), area.maxX - side / 2 - 8)
            let y = min(max(held.point.y - 44, window.insets.top + side / 2 + 8), area.maxY - side / 2 - 8)
            return DropFrame(x, y, side, side, corner: 26)
        }
    }
}
