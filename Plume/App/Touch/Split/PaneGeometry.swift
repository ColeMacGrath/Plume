import SwiftUI

/// One half of a split: left or top, and right or bottom.
nonisolated enum PaneSide {
    /// Left or top, and right or bottom.
    case first, second
    /// The opposite half.
    var other: PaneSide { self == .first ? .second : .first }
}

/// Where two pages stand.
///
/// Side by side where there is room, one above the other on a screen as narrow as an iPhone.
nonisolated struct PaneGeometry: Equatable {
    /// The room between both pages.
    static let gap: CGFloat = 12
    /// A page never gets smaller than this part of the window.
    static let least: CGFloat = 0.25
    /// Nor narrower or lower than this.
    private static let narrowest: CGFloat = 200
    /// Room for two comfortable columns in an upright window.
    ///
    /// An open iPhone Duo held upright is narrower, so its pages already stand where its fold divides them.
    private static let columns: CGFloat = 700
    /// Dragging the divider past this closes the smaller half.
    static let closes: CGFloat = 0.18

    /// Whether one page stands above the other.
    let isStacked: Bool
    /// The left or upper page.
    let first: CGRect
    /// The right or lower page.
    let second: CGRect
    /// The parts that a person can give the first page.
    ///
    /// Nil where a fold decides, or where both have only the least room.
    let range: ClosedRange<CGFloat>?
    private let size: CGSize

    /// Divides a window, at the fold if there is one.
    ///
    /// - Parameters:
    ///   - size: The room for both pages.
    ///   - fold: The fold of an open iPhone Duo, in the same coordinates.
    ///   - share: The part of the first page.
    ///   - gap: The room between both, which a person can hide.
    init(size: CGSize, fold: CGRect?, share: CGFloat = 0.5, gap: CGFloat = PaneGeometry.gap) {
        self.size = size
        // A partly folded iPhone Duo always splits at its fold.
        if let fold {
            range = nil
            isStacked = fold.width > fold.height
            let extra = max(0, gap - min(fold.width, fold.height)) / 2,
                start = (isStacked ? fold.minY : fold.minX) - extra, end = (isStacked ? fold.maxY : fold.maxX) + extra
            first =
                isStacked
                ? CGRect(x: 0, y: 0, width: size.width, height: start)
                : CGRect(x: 0, y: 0, width: start, height: size.height)
            second =
                isStacked
                ? CGRect(x: 0, y: end, width: size.width, height: size.height - end)
                : CGRect(x: end, y: 0, width: size.width - end, height: size.height)
            return
        }
        // Two narrow columns next to the sidebar are worse than two wide halves in a tall window.
        isStacked = size.width < 560 || size.width < Self.columns && size.height > size.width
        let length = (isStacked ? size.height : size.width) - gap,
            least = min(0.5, max(Self.least, Self.narrowest / length)),
            part = length * min(max(share, least), 1 - least)
        range = least < 0.5 ? least...(1 - least) : nil
        if isStacked {
            first = CGRect(x: 0, y: 0, width: size.width, height: part)
            second = CGRect(x: 0, y: part + gap, width: size.width, height: length - part)
        } else {
            first = CGRect(x: 0, y: 0, width: part, height: size.height)
            second = CGRect(x: part + gap, y: 0, width: length - part, height: size.height)
        }
    }

    /// Divides a small picture of the window in two equal halves.
    ///
    /// - Parameters:
    ///   - size: The room for both.
    ///   - isStacked: Whether the pages stand one above the other in the window.
    ///   - gap: The room between both.
    init(size: CGSize, isStacked: Bool, gap: CGFloat) {
        self.size = size
        self.isStacked = isStacked
        range = nil
        let part = max(0, (isStacked ? size.height : size.width) - gap) / 2
        let half = isStacked ? CGSize(width: size.width, height: part) : CGSize(width: part, height: size.height)
        first = CGRect(origin: .zero, size: half)
        second = first.offsetBy(dx: isStacked ? 0 : part + gap, dy: isStacked ? part + gap : 0)
    }

    /// The place of one half.
    subscript(side: PaneSide) -> CGRect { side == .first ? first : second }

    /// The part that the first page really has, which can differ from the one asked for.
    var share: CGFloat {
        let first = isStacked ? first.height : first.width, second = isStacked ? second.height : second.width
        return first + second > 0 ? first / (first + second) : 0.5
    }

    /// The line between both pages.
    var divider: CGRect {
        isStacked
            ? CGRect(x: 0, y: first.maxY, width: size.width, height: second.minY - first.maxY)
            : CGRect(x: first.maxX, y: 0, width: second.minX - first.maxX, height: size.height)
    }

    /// The half under a point.
    func side(at point: CGPoint) -> PaneSide {
        (isStacked ? point.y < divider.midY : point.x < divider.midX) ? .first : .second
    }

    /// How much of the window a drag covers.
    func part(of travel: CGSize) -> CGFloat {
        isStacked ? travel.height / max(size.height, 1) : travel.width / max(size.width, 1)
    }
}
