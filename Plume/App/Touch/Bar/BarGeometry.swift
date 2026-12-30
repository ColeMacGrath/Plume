import SwiftUI

/// The buttons of the bar.
///
/// Back and Forward exist only when there is a page to go to.
nonisolated enum BarControl: Hashable, CaseIterable {
    /// The buttons of the bar.
    case back, forward, spaces, main, tabs
}

/// Where a piece of glass is and how big it is.
nonisolated struct DropFrame: Equatable {
    /// Its middle.
    var center: CGPoint
    /// Its size.
    var size: CGSize
    /// How round it is.
    var corner: CGFloat = 100

    /// Creates a place from its middle and size.
    init(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, corner: CGFloat = 100) {
        center = CGPoint(x: x, y: y)
        size = CGSize(width: max(1, width), height: max(1, height))
        self.corner = corner
    }

    /// The same drop somewhere else.
    func moved(_ x: CGFloat, _ y: CGFloat) -> DropFrame {
        var copy = self
        copy.center.x += x
        copy.center.y += y
        return copy
    }

    /// The same place with another size.
    func resized(_ width: CGFloat, _ height: CGFloat) -> DropFrame {
        DropFrame(center.x, center.y, width, height, corner: corner)
    }
}

/// The resting places of the bar for one window size.
///
/// The bar is at the bottom. Where the system puts its own bars on a side, iPhone Duo closed or open in landscape, the round buttons go to that side
/// and the address stays at the bottom, where its name fits.
nonisolated struct BarGeometry: Equatable {
    /// The size of the window.
    var size = CGSize(width: 402, height: 874)
    /// The safe areas of the window.
    var insets = EdgeInsets()
    /// The side with the bar, or nil for the bottom.
    var rail: HorizontalEdge?
    /// The side the person chose for the address on a large screen with side buttons.
    ///
    /// Nil keeps it beside the buttons.
    var addressEdge: HorizontalEdge?
    /// The part of the window a partly folded iPhone Duo bends.
    ///
    /// Nothing to press goes there.
    var fold: CGRect?
    /// False for the half of a split that doesn't touch the bottom.
    var hasBar = true
    /// Whether there is a page before.
    var hasBack = false
    /// Whether there is a next page.
    var hasForward = false
    /// The width the main button needs for its words.
    var wish: CGFloat = 180

    /// Points the strip and the selected item away from the bar.
    ///
    /// With side buttons every strip stands beside them, under the thumb.
    var outward: CGVector {
        switch rail {
        case .trailing: CGVector(dx: -1, dy: 0)
        case .leading: CGVector(dx: 1, dy: 0)
        case nil: CGVector(dx: 0, dy: -1)
        }
    }

    /// The closed iPhone Duo: side buttons on a small screen.
    ///
    /// The address fills the line, within reach of either thumb.
    var isAddressFull: Bool { rail != nil && min(size.width, size.height) < 560 }
    /// The side the address stands on.
    var addressSide: HorizontalEdge { isAddressFull ? rail ?? .trailing : addressEdge ?? rail ?? .trailing }

    /// Whether the strip of the address stands on the side without buttons, under the other thumb.
    var opensFar: Bool { rail != nil && addressSide != rail }

    /// Where the strip of a button starts.
    func anchor(_ control: BarControl) -> CGPoint {
        rail == nil ? rest(control).center : CGPoint(x: railX, y: rest(control).center.y)
    }

    /// Room the round buttons keep for themselves beside the page.
    var railWidth: CGFloat { rail == nil ? 0 : 86 }
    /// The room the buttons take on the left.
    var leadingRoom: CGFloat { rail == .leading ? railWidth : 0 }
    /// The room the buttons take on the right.
    var trailingRoom: CGFloat { rail == .trailing ? railWidth : 0 }
    /// What covers the page, so websites keep their content clear of the clock and of a side bar.
    var pageInsets: EdgeInsets {
        EdgeInsets(
            top: insets.top, leading: max(insets.leading, leadingRoom), bottom: insets.bottom,
            trailing: max(insets.trailing, trailingRoom))
    }
    /// How far the end of a page can scroll up, so its last button never stays under the bar.
    var scrollRoom: CGFloat {
        guard hasBar else { return insets.bottom }
        let main = rest(.main)
        return size.height - main.center.y + main.size.height / 2 + 12
    }
    /// What covers a page of Plume’s own, which has nothing to show behind the bar.
    ///
    /// Its last button stays above the bar, or can scroll there when the words need the whole window.
    var messageInsets: EdgeInsets {
        var covered = pageInsets
        covered.bottom = max(covered.bottom, scrollRoom)
        return covered
    }
    /// With a side bar, the camera, clock and signal fill the top of that side down to here.
    private static let clockColumn: CGFloat = 168
    /// Whether the window has room for more than an iPhone shows.
    var isWide: Bool { rail == nil && size.width > 560 }

    /// The middle of the rail.
    private var railX: CGFloat { rail == .leading ? 43 : size.width - 43 }
    /// The middle of the bottom bar.
    private var baseline: CGFloat { size.height - max(insets.bottom, 10) - 26 }

    /// Where a button stands when nothing is open.
    func rest(_ control: BarControl) -> DropFrame {
        if rail != nil { return railRest(control) }
        // A fold down the middle of a wide window would cut a centered bar, so the whole bar moves to one half.
        if isWide, let fold, fold.height > fold.width { return narrowRest(control, from: fold.maxX) }
        return isWide ? wideRest(control) : narrowRest(control, from: 0)
    }

    private func narrowRest(_ control: BarControl, from start: CGFloat) -> DropFrame {
        let crowded = hasBack || hasForward
        let side: CGFloat = crowded ? 44 : 52, margin: CGFloat = crowded ? 14 : 22, gap: CGFloat = crowded ? 11 : 20
        let left = start + margin + (side + gap) * (hasBack ? 2 : 1),
            right = size.width - margin - (side + gap) * (hasForward ? 2 : 1)
        let room = right - left, width = crowded ? room : min(max(wish, 88), room)
        let middle = min(max((start + size.width) / 2, left + width / 2), right - width / 2)
        switch control {
        case .spaces: return DropFrame(start + margin + side / 2, baseline, side, side)
        case .tabs: return DropFrame(size.width - margin - side / 2, baseline, side, side)
        case .main: return DropFrame(middle, baseline, width, crowded ? 48 : 52)
        case .back:
            return hasBack
                ? DropFrame(start + margin + side * 1.5 + gap, baseline, side, side)
                : DropFrame(middle, baseline, 20, 20)
        case .forward:
            return hasForward
                ? DropFrame(size.width - margin - side * 1.5 - gap, baseline, side, side)
                : DropFrame(middle, baseline, 20, 20)
        }
    }

    private func wideRest(_ control: BarControl) -> DropFrame {
        let middle = size.width / 2, half = min(max(wish, 180), 300) / 2, step: CGFloat = 72
        switch control {
        case .main: return DropFrame(middle, baseline, half * 2, 52)
        case .back:
            return hasBack ? DropFrame(middle - half - 46, baseline, 52, 52) : DropFrame(middle, baseline, 20, 20)
        case .forward:
            return hasForward ? DropFrame(middle + half + 46, baseline, 52, 52) : DropFrame(middle, baseline, 20, 20)
        case .spaces: return DropFrame(middle - half - 46 - (hasBack ? step : 0), baseline, 52, 52)
        case .tabs: return DropFrame(middle + half + 46 + (hasForward ? step : 0), baseline, 52, 52)
        }
    }

    /// From the top: Back and Forward, Spaces, then Tabs on the same line as the address.
    private func railRest(_ control: BarControl) -> DropFrame {
        let bottom = size.height - max(insets.bottom, 24) - 26, step: CGFloat = 72
        switch control {
        case .tabs: return DropFrame(railX, bottom, 52, 52)
        case .main:
            let room = addressRoom, whole = room.upperBound - room.lowerBound,
                width = isAddressFull ? whole : min(max(wish, 140), whole, 300)
            return DropFrame(
                addressSide == .leading ? room.lowerBound + width / 2 : room.upperBound - width / 2, bottom, width, 52)
        case .spaces: return DropFrame(railX, bottom - step, 52, 52)
        case .back:
            return hasBack
                ? DropFrame(railX, bottom - step * (hasForward ? 3 : 2), 52, 52)
                : DropFrame(railX, bottom - step, 20, 20)
        case .forward:
            return hasForward ? DropFrame(railX, bottom - step * 2, 52, 52) : DropFrame(railX, bottom - step, 20, 20)
        }
    }

    /// The bottom line beside the round buttons.
    ///
    /// A fold down the middle leaves the half on the side of the address.
    private var addressRoom: ClosedRange<CGFloat> {
        var left = leadingRoom + 14, right = size.width - trailingRoom - 14
        if let fold, fold.height > fold.width {
            if addressSide == .leading { right = min(right, fold.minX - 10) } else { left = max(left, fold.maxX + 10) }
        }
        return left...max(left, right)
    }

    /// The small address the bar becomes while reading.
    ///
    /// It never leaves the window or its side of a fold, so the end of a long site stays readable.
    func pill(width wanted: CGFloat) -> DropFrame {
        let isAside = isWide || rail != nil || (fold.map { $0.height > $0.width } ?? false)
        let middle = isAside ? rest(.main).center.x : size.width / 2
        let room = isAside ? addressRoom : 12...max(12, size.width - 12)
        let width = min(wanted, room.upperBound - room.lowerBound), half = width / 2
        return DropFrame(
            min(max(middle, room.lowerBound + half), room.upperBound - half),
            size.height - max(insets.bottom - 7, 27), width, 30)
    }

    /// Where a button waits while another one is in use.
    func away(_ control: BarControl) -> CGVector {
        control == .main || rail == nil ? CGVector(dx: 0, dy: 120) : CGVector(dx: outward.dx * -110, dy: 0)
    }

    /// The main button grown into a card.
    ///
    /// It stays on one side of a fold and above the keyboard.
    func card(height wanted: CGFloat, keyboard: CGFloat) -> DropFrame {
        let main = rest(.main), top = max(insets.top, 12) + 8
        let bottom = keyboard > 0 ? keyboard + 12 : (rail == nil ? max(insets.bottom - 14, 14) : 18)
        var low = size.height - bottom, high = top, left: CGFloat = 12, right = size.width - 12
        if rail != nil { left = 14; right = size.width - 14 }
        if let fold {
            if fold.width > fold.height {
                if low - fold.maxY > 150 { high = max(high, fold.maxY + 8) } else { low = min(low, fold.minY - 8) }
            } else if addressSide == .leading {
                right = min(right, fold.minX - 10)
            } else {
                left = max(left, fold.maxX + 10)
            }
        }
        let height = min(wanted, low - high)
        // A card lifted by the keyboard would slide under the clock, so it stands beside it.
        if low - height < Self.clockColumn {
            if rail == .trailing { right = min(right, size.width - railWidth) }
            if rail == .leading { left = max(left, railWidth) }
        }
        let width = min(right - left, 376)
        // Back or Forward push the main button aside. On a narrow screen the card stays in the middle.
        let x =
            rail == nil && !isWide ? (left + right) / 2 : min(max(main.center.x, left + width / 2), right - width / 2)
        return DropFrame(x, low - height / 2, width, height, corner: 34)
    }
}
