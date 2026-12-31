import Testing
@testable import Plume

#if os(macOS)
    import AppKit
    import SwiftUI
#endif

/// Checks geometry, interruptions and the lifetime of a page picture.
@MainActor struct GenieTests {
    @Test(arguments: [112, 192], [ColorScheme.light, .dark])
    func roundedPreview(side: Int, appearance: ColorScheme) throws {
        // The white border contrasts with the blue backdrop sampled from the center.
        let length = CGFloat(side)
        let tile = Color.white.frame(width: length, height: length)
            .overlay { Color.blue.padding(length / 8) }
        let image = try #require(ImageRenderer(content: tile).cgImage)
        let pin = ShelfPin(id: UUID(), title: nil, site: "birds.example", image: image, open: false)
        let trip = ShelfTrip(home: nil, pin: pin, icon: .zero, still: false)
        let preview = GenieContent(trip: trip)
            .frame(width: length + 64, height: length + 64)
            .environment(\.colorScheme, appearance)
        let rendered = try #require(ImageRenderer(content: preview).cgImage)
        let bitmap = NSBitmapImageRep(cgImage: rendered)
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        Attachment.record(data, named: "Pin preview \(side), \(appearance).png")
        // Sample one pixel inside the artwork. The blue gradient varies slightly across a row.
        let edges = [33, side + 30]
        for y in edges {
            for x in edges {
                let corner = try #require(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                #expect(corner.blueComponent - corner.redComponent > 0.6)
            }
            let border = try #require(bitmap.colorAt(x: side / 2 + 32, y: y)?.usingColorSpace(.sRGB))
            #expect(min(border.redComponent, border.greenComponent, border.blueComponent) > 0.95)
        }
        #expect(trip.pin.image === image)
    }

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
