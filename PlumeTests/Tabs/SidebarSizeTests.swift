import SwiftUI
import Testing
@testable import Plume

/// Checks the sizes a dragged edge can reach, what is remembered, and where the pinned tiles stand.
@MainActor struct SidebarSizeTests {
    @Test(arguments: [
        (SidebarSize.full, 146.0, SidebarSize.full), (.full, 145, .rail), (.full, 40, .rail), (.full, 39, .hidden),
        (.rail, 168, .rail), (.rail, 169, .full), (.rail, 34, .rail), (.rail, 33, .hidden),
        (.hidden, 48, .hidden), (.hidden, 49, .rail), (.hidden, 168, .rail), (.hidden, 169, .full),
        (.full, -500, .hidden), (.hidden, 9000, .full),
    ])
    func `A dragged edge changes size at its own limits`(from: SidebarSize, edge: Double, to: SidebarSize) {
        #expect(from.dragged(to: edge) == to)
        // Resting at the same place never moves on to a third size.
        #expect(to.dragged(to: edge) == to)
    }

    @Test(arguments: SidebarSize.allSizes, [CGFloat.nan, .infinity, -.infinity])
    func `An edge that is not a number changes nothing`(size: SidebarSize, edge: CGFloat) {
        #expect(size.dragged(to: edge) == size)
    }

    @Test func `Each size takes its own room from the page`() {
        #expect(SidebarSize.full.column(full: 300) == 300)
        #expect(SidebarSize.rail.column(full: 300) == Theme.rail)
        #expect(SidebarSize.hidden.column(full: 300) == 0)
    }

    @Test(arguments: [
        ("full full 248", SidebarSize.full, SidebarSize.full, 248.0), ("rail rail 300", .rail, .rail, 300),
        ("hidden rail 208", .hidden, .rail, 208), ("hidden hidden 260", .hidden, .full, 260),
        ("full rail 5", .full, .rail, 208), ("rail full 1e300", .rail, .full, 360), ("rail full -8", .rail, .full, 208),
    ])
    func `A saved choice always fits the design`(text: String, size: SidebarSize, last: SidebarSize, width: Double)
        throws
    {
        let choice = try #require(SidebarChoice(text))
        #expect(choice.size == size && choice.last == last && choice.width == width)
        #expect(SidebarChoice(choice.text) == choice)
    }

    @Test(arguments: [
        "", " ", "full", "full full", "full full wide", "full full nan", "full full inf", "wide full 248",
        "full wide 248", "FULL full 248", "full full 248 1", "full\nfull 248", String(repeating: "full ", count: 9000),
    ])
    func `Damaged saved text is refused`(text: String) {
        #expect(SidebarChoice(text) == nil)
    }

    @Test func `A width stays inside its range and inside the window`() {
        let width = SidebarWidth()
        #expect(width.live == Theme.sidebar && !width.narrow && !width.crowded)
        width.follow(.nan)
        #expect(width.live == Theme.sidebar)
        width.follow(100.4)
        #expect(width.live == 208 && width.narrow)
        #expect(width.resting == Theme.sidebar)
        width.restore()
        #expect(width.live == Theme.sidebar && !width.narrow)
        width.follow(100.4)
        width.settle()
        #expect(width.resting == 208)
        width.follow(5000)
        #expect(width.live == 360 && !width.narrow)
        width.settle()
        // The page keeps its room, so a smaller window lowers the limit without forgetting the choice.
        width.fit(SidebarWidth.limit(in: 760))
        #expect(width.limit == 248 && width.crowded && width.resting == 360)
        width.follow(300)
        #expect(width.live == 248)
        width.settle()
        #expect(!width.crowded)
        width.fit(SidebarWidth.limit(in: 4000))
        #expect(width.limit == 360)
    }

    @Test func `The standard sidebar still fits the smallest window`() {
        #expect(SidebarWidth.limit(in: Theme.minimum.width) >= Theme.sidebar)
        #expect(Theme.sidebarRange.contains(Theme.sidebar))
    }

    @Test(arguments: [(76.0, 1), (208, 3), (231, 3), (232, 4), (248, 4), (295, 4), (296, 5), (360, 5)])
    func `Pins use as many columns as fit`(sidebar: Double, columns: Int) {
        #expect(PinLayout.columns(in: sidebar - 2 * Theme.inset) == columns)
    }

    @Test(arguments: PinCase.all)
    func `Lines of pins add up around a wide one`(pins: PinCase) {
        let layout = PinLayout {
            ForEach(0..<pins.count, id: \.self) { index in
                Color.clear.frame(height: 38).layoutValue(key: PinLayout.Wide.self, value: pins.wide.contains(index))
            }
        }
        let host = NSHostingView(rootView: layout.frame(width: pins.width))
        #expect(abs(host.fittingSize.height - pins.height) < 0.5)
        #expect(abs(host.fittingSize.width - pins.width) < 0.5)
    }
}

/// A number of tiles, each 38 points high, and the height they should need.
struct PinCase: Sendable {
    let width: CGFloat
    let count: Int
    var wide: [Int] = []
    let height: CGFloat

    nonisolated static let all: [PinCase] = [
        PinCase(width: 56, count: 6, height: 238),
        PinCase(width: 228, count: 0, height: 0),
        PinCase(width: 228, count: 1, height: 38),
        PinCase(width: 228, count: 4, height: 38),
        PinCase(width: 228, count: 5, height: 83),
        PinCase(width: 340, count: 5, height: 38),
        // A wide member ends the line before it and starts a new one after it.
        PinCase(width: 228, count: 6, wide: [2], height: 128),
        PinCase(width: 228, count: 3, wide: [0, 1, 2], height: 128),
    ]
}

extension SidebarSize {
    /// Every size, for checks that must hold in all of them.
    nonisolated fileprivate static let allSizes: [SidebarSize] = [.full, .rail, .hidden]
}
