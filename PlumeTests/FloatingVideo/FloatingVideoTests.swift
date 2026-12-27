import Testing
@testable import Plume

#if os(macOS)
    import AppKit
#endif

/// Checks compact placement and lifetime without using a media site.
@MainActor struct FloatingVideoTests {
    @Test func `The visible frame can belong to another display`() throws {
        let screen = CGRect(x: -1440, y: 50, width: 1440, height: 830)
        let corner = try #require(FloatingVideoModel.corner(screen))
        #expect(screen.contains(corner))
        #expect(corner.maxX == -16)
        #expect(corner.minY == 66)
        #expect(FloatingVideoModel.corner(.zero) == nil)
    }

    @Test func `A tab reset releases compact mode and forgets the authority`() {
        let page = PageNavigation()
        var restored = 0
        page.video.sample { restored += 1 }
        #expect(page.video.floatingSite == "birds.example")
        page.reset()
        page.reset()
        #expect(!page.video.presenting && page.video.floatingSite == nil)
        #expect(restored == 1)
    }
}
