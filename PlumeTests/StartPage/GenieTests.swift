import Testing
@testable import Plume

#if os(macOS)
    import AppKit
#endif

/// Checks geometry, interruptions and the lifetime of a page picture.
@MainActor struct GenieTests {
    @Test func `Edges travel from the tile to the entire viewport`() {
        let size = CGSize(width: 900, height: 620)
        let icon = CGRect(x: 66, y: 400, width: 60, height: 60)
        let start = GenieShape(progress: 0, icon: icon, size: size)
        #expect(start.left == 78 && start.right == 114 && start.top == 412)
        #expect(start.opacity == 0 && start.pull == 1)
        let mid = GenieShape(progress: 0.5, icon: icon, size: size)
        #expect(mid.top > 0 && mid.top < 10 && mid.bottom > 448 && mid.bottom < 475)
        #expect(mid.pull > 0.9 && mid.pull < 1)
        let end = GenieShape(progress: 1, icon: icon, size: size)
        #expect(end.top == 0 && end.bottom == size.height && end.pull == 0)
        #expect(end.shadow == 0 && end.iconOpacity == 0)
    }

    @Test func `A second reversal continues from the exact same frame`() {
        let now = Date.now
        let flight = GenieFlight(from: 0, to: 1, start: now, seconds: 0.52)
        let moment = now.addingTimeInterval(0.27)
        let back = flight.reversed(at: moment)
        #expect(back.from == flight.progress(at: moment))
        #expect(back.to == 0)
        let later = moment.addingTimeInterval(0.15)
        let again = back.reversed(at: later)
        #expect(again.from == back.progress(at: later))
        #expect(again.progress(at: later.addingTimeInterval(1)) == 1)
    }

    @Test func `A shelf without a start tab flies unless motion is reduced`() {
        let pin = ShelfPin(id: UUID(), title: nil, site: "maps.example", image: nil, open: false)
        let trip = ShelfTrip(home: nil, pin: pin, icon: .zero, still: false)
        #expect(trip.flight?.from == 0 && trip.flight?.to == 1)
        #expect(ShelfTrip(home: nil, pin: pin, icon: .zero, still: true).flight == nil)
    }

    @Test func `No page pixels remain in a resting route`() {
        let pin = ShelfPin(id: UUID(), title: nil, site: "maps.example", image: nil, open: true)
        var trip = ShelfTrip(home: UUID(), pin: pin, icon: .zero, still: false)
        trip.picture = NSImage(size: CGSize(width: 1, height: 1))
        trip.settle()
        #expect(trip.picture == nil && trip.flight == nil)
        #expect(ShelfTrip(home: UUID(), pin: pin, icon: .zero, still: true).flight == nil)
    }
}
