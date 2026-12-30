import SwiftUI

/// A new tab in the touch style: the space, the day and the pinned sites.
///
/// On an iPhone the sites stand just above the bar, where the thumb is. A large screen keeps them in one line under the name, like the Mac.
/// On a partly folded iPhone Duo the name takes one half and the sites the other.
struct StartPage: View {
    /// The window.
    let stage: Stage
    /// Nil for a copy that only shows, during a swipe or behind an opening circle.
    let tab: TouchTab?
    /// The size and safe areas.
    let window: BarGeometry

    var body: some View {
        let places = StartPlaces(window: window, count: stage.pins.count)
        ZStack(alignment: .topLeading) {
            header(places).frame(width: places.header.width, height: places.header.height).offset(
                x: places.header.minX, y: places.header.minY)
            TouchShelfView(stage: stage, tab: tab, metrics: .touch, most: places.rows)
                .frame(width: places.shelf.width, height: places.shelf.height)
                .offset(x: places.shelf.minX, y: places.shelf.minY)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            SpaceBackdrop(color: stage.browser.space.color, top: 0.32, bottom: 0.06)
        }
        .contentShape(.rect)
    }

    private func header(_ places: StartPlaces) -> some View {
        let space = stage.browser.space, height = places.header.height
        return VStack(spacing: 10) {
            if height > 176 {
                SpaceMark(space: space)
                    .imageScale(.large)
                    .spaceInk(space.isPrivate ? .primary : space.color)
                    .frame(width: 76, height: 76)
                    .background(space.color.opacity(0.14), in: .circle)
            }
            if height > 48 { Text(space.name).font(.largeTitle.bold()).lineLimit(1).minimumScaleFactor(0.6) }
            if height > 92 {
                StartDate().muted()
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .padding(.horizontal, 12)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}

/// Where the name and the pinned sites stand on a start page.
nonisolated struct StartPlaces: Equatable {
    /// The room for the name of the space.
    let header: CGRect
    /// The room for the pinned sites.
    let shelf: CGRect
    /// How many lines of sites fit.
    let rows: Int

    /// Measures the start page.
    init(window: BarGeometry, count: Int) {
        let metrics = ShelfMetrics.touch, size = window.size
        let left = max(window.leadingRoom, window.insets.leading) + 14,
            right = size.width - max(window.trailingRoom, window.insets.trailing) - 14
        let top = max(window.insets.top, 12) + 8
        // A half of a split that doesn't reach the bottom has no bar to stay clear of.
        let bottom = size.height - (window.hasBar ? max(window.insets.bottom, 10) + 52 + 22 : 14)
        func lines(_ width: CGFloat, _ height: CGFloat) -> (rows: Int, height: CGFloat) {
            let fit = TouchShelfLayout.rows(count: count, in: CGSize(width: width, height: height), metrics: metrics)
            return (fit.rows, CGFloat(fit.rows) * metrics.row + fit.dots)
        }
        if let fold = window.fold, fold.height > fold.width {
            let (rows, height) = lines(right - fold.maxX - 14, bottom - top)
            self.rows = rows
            header = CGRect(x: left, y: top, width: fold.minX - 14 - left, height: bottom - top)
            shelf = CGRect(
                x: fold.maxX + 14, y: (top + bottom - height) / 2, width: right - fold.maxX - 14, height: height)
            return
        }
        if let fold = window.fold {
            let (rows, height) = lines(right - left, bottom - fold.maxY - 14)
            self.rows = rows
            header = CGRect(x: left, y: top, width: right - left, height: fold.minY - 14 - top)
            shelf = CGRect(x: left, y: (fold.maxY + bottom - height) / 2, width: right - left, height: height)
            return
        }
        let (rows, height) = lines(right - left, bottom - top)
        self.rows = rows
        let room = bottom - top - height
        if size.width < 560 {
            header = CGRect(x: left, y: top, width: right - left, height: max(0, room - 12))
            shelf = CGRect(x: left, y: bottom - height, width: right - left, height: height)
        } else {
            // Together in the middle, with air between them.
            let gap = min(56, max(0, room * 0.12)), head = max(0, min(190, room - gap)),
                start = top + (room - gap - head) / 2
            header = CGRect(x: left, y: start, width: right - left, height: head)
            shelf = CGRect(x: left, y: start + head + gap, width: right - left, height: height)
        }
    }
}

#if DEBUG
    #Preview("Two pins") {
        TouchPreview(sites: [], pins: 2) { StartPage(stage: $0, tab: $0.browser.tab, window: $0.window) }
    }
    #Preview("Pages of pins") {
        TouchPreview(sites: [], pins: 60) { StartPage(stage: $0, tab: $0.browser.tab, window: $0.window) }
    }
    #Preview("Private") {
        TouchPreview(sites: [], isPrivate: true) {
            StartPage(stage: $0, tab: $0.browser.tab, window: $0.window)
        }
    }
#endif
