import CoreGraphics

/// Two tabs of a space on screen together.
struct TabSplit {
    /// The tab on the left or on top.
    let first: TouchTab
    /// The tab on the right or below.
    let second: TouchTab
    /// The part of the window the first one takes.
    var share: CGFloat = 0.5

    /// The tab on one half.
    subscript(side: PaneSide) -> TouchTab { side == .first ? first : second }

    /// The half of a tab, or nil for any other tab.
    func side(of tab: TouchTab) -> PaneSide? { tab === first ? .first : tab === second ? .second : nil }
    /// Whether a tab is one of both.
    func contains(_ tab: TouchTab) -> Bool { side(of: tab) != nil }
    /// The other tab.
    func partner(of tab: TouchTab) -> TouchTab? { side(of: tab).map { self[$0.other] } }
}
