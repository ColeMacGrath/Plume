import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import Plume

/// Checks the row's hit boundaries, space limits and untrusted display data.
struct StartPageTests {
    /// Read alpha from a known RGBA layout, independent of the renderer's native pixel format.
    private func alpha(_ image: CGImage) throws -> [UInt8] {
        let bitmap = unsafe CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        let context = try #require(bitmap)
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let bytes = try #require(context.makeImage()?.dataProvider?.data) as Data
        return stride(from: 3, to: bytes.count, by: 4).map { bytes[$0] }
    }

    @MainActor @Test(arguments: [62, 70], [112, 192])
    func `Only the displayed shelf image has rounded corners`(side: Int, pixels: Int) throws {
        let bitmap = unsafe CGContext(
            data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        let context = try #require(bitmap)
        context.setFillColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: pixels, height: pixels))
        let image = try #require(context.makeImage())
        let pin = ShelfPin(id: UUID(), title: nil, site: "birds.example", image: image, open: true)
        let inset = ShelfTuning.compact.imageInset(for: Double(side))
        let renderer = ImageRenderer(content: PinPicture(pin: pin, side: CGFloat(side), inset: inset))
        renderer.scale = 2
        let result = try #require(renderer.cgImage)
        let mask = try alpha(result)
        let edge = Int(inset * 2) + 1
        #expect(result.width == side * 2 && result.height == side * 2)
        for x in [edge, result.width - edge - 1] {
            for y in [edge, result.height - edge - 1] {
                #expect(mask[y * result.width + x] == 0)
            }
            #expect(mask[side * result.width + x] == 255)
        }
        #expect(pin.image === image)
        #expect(try alpha(image).allSatisfy { $0 == 255 })
    }

    @MainActor @Test func `A wide icon keeps its proportions and transparent center`() throws {
        let bitmap = unsafe CGContext(
            data: nil, width: 100, height: 50, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        let context = try #require(bitmap)
        context.fill(CGRect(x: 0, y: 0, width: 100, height: 50))
        context.clear(CGRect(x: 40, y: 15, width: 20, height: 20))
        let image = try #require(context.makeImage())
        let pin = ShelfPin(id: UUID(), title: nil, site: "birds.example", image: image, open: true)
        let renderer = ImageRenderer(content: PinPicture(pin: pin, side: 70))
        renderer.scale = 2
        let result = try #require(renderer.cgImage)
        let mask = try alpha(result)
        #expect(mask[70 * result.width + 70] == 0)
        #expect(mask[70 * result.width + 40] == 255)
        #expect(mask[30 * result.width + 70] == 0)
        #expect(mask[46 * result.width + 21] == 0)
    }

    @MainActor @Test func `A missing picture still draws the site initial`() throws {
        let pin = ShelfPin(id: UUID(), title: nil, site: "birds.example", image: nil, open: false)
        let renderer = ImageRenderer(content: PinPicture(pin: pin, side: 62))
        let image = try #require(renderer.cgImage)
        let mask = try alpha(image)
        #expect(pin.initial == "B" && mask.contains { $0 > 0 })
        #expect(mask.first == 0)
    }

    @Test func `The compact plate fits one full target per pin without changing the hover curve`() {
        for count in 1...8 {
            let layout = ShelfLayout(count: count, pointer: 400, growth: 0, width: 800, tuning: .compact)
            #expect(layout.plateWidth == Double(count * 76))
            #expect(layout.index(at: layout.plateLeft) == 0)
            #expect(layout.index(at: (layout.plateLeft + layout.plateWidth).nextDown) == count - 1)
            let hover = ShelfLayout(count: count, pointer: 400, growth: 1, width: 800, tuning: .compact)
            let reference = ShelfLayout(count: count, pointer: 400, growth: 1, width: 800, tuning: ShelfTuning())
            #expect(hover.icons == reference.icons)
        }
    }

    @Test func `Only the shelf image grows faster inside the original target`() {
        let tuning = ShelfTuning.compact
        #expect(tuning.rest - 2 * tuning.imageInset(for: tuning.rest) == 42)
        #expect(tuning.largest - 2 * tuning.imageInset(for: tuning.largest) == 56)
        #expect(tuning.imageInset(for: 66) == 8.5)
    }

    @Test func `Custom artwork covers the largest shelf at full magnification on Retina`() {
        let settings = SettingsModel()
        settings.shelfSize = .large
        settings.shelfMagnification = .strong
        let tuning = settings.shelfTuning
        let side = tuning.largest - 2 * tuning.imageInset(for: tuning.largest)
        #expect(side == 88)
        #expect(Double(IsolatedImage.pinSide) >= 2 * side)
    }

    @Test func `Every exact midpoint belongs to the next icon throughout growth`() {
        var tuning = ShelfTuning()
        #expect(tuning.largest == 70)
        #expect(tuning.rest == 62)
        let rest = ShelfLayout(count: 8, pointer: 336, growth: 0, width: 748, tuning: tuning)
        #expect(rest.index(at: 678) == nil)
        #expect(rest.index(at: 70) == 0)
        var mismatches = 0
        for size in 62...140 {
            tuning.largest = Double(size)
            for percent in 0...100 {
                for index in 1...7 {
                    let x = Double(70 + index * 76)
                    let layout = ShelfLayout(
                        count: 8, pointer: x, growth: Double(percent) / 100, width: 748, tuning: tuning)
                    if layout.pointed != index || layout.index(at: x) != index
                        || layout.index(at: x.nextDown) != index - 1 || layout.index(at: x.nextUp) != index
                    {
                        mismatches += 1
                    }
                }
            }
        }
        #expect(mismatches == 0)
    }

    @Test func `Magnification leaves room for both paging controls`() {
        let tuning = ShelfTuning()
        for width in [464.0, 512, 600, 748] {
            let count = ShelfLayout.capacity(width: width, count: 1000, tuning: tuning)
            #expect((1...8).contains(count))
            for index in 0..<count {
                let x = ShelfLayout.center(of: index, count: count, width: width, tuning: tuning)
                let layout = ShelfLayout(count: count, pointer: x, growth: 1, width: width, tuning: tuning)
                #expect(layout.icons[index].side == 70)
                #expect(layout.index(at: x) == index)
                #expect(layout.plateLeft >= 34)
                #expect(layout.plateLeft + layout.plateWidth <= width - 34)
            }
        }
        #expect(ShelfLayout(count: 0, pointer: .nan, growth: 1, width: 748, tuning: tuning).pointed == nil)
    }

    @Test func `All shelf preferences leave room for their enlarged icons and paging arrows`() {
        let settings = SettingsModel()
        for size in SettingsModel.ShelfSize.allCases {
            settings.shelfSize = size
            for magnification in SettingsModel.ShelfMagnification.allCases {
                settings.shelfMagnification = magnification
                let tuning = settings.shelfTuning
                #expect(tuning.plateHeight >= tuning.largest + 6)
                for width in [464.0, 748.0] {
                    let count = ShelfLayout.capacity(width: width, count: 100, tuning: tuning)
                    for index in 0..<count {
                        let x = ShelfLayout.center(of: index, count: count, width: width, tuning: tuning)
                        let layout = ShelfLayout(count: count, pointer: x, growth: 1, width: width, tuning: tuning)
                        #expect(layout.index(at: x) == index)
                        #expect(layout.icons[index].side == tuning.largest)
                        #expect(layout.plateLeft >= 34)
                        #expect(layout.plateLeft + layout.plateWidth <= width - 34)
                    }
                }
            }
        }
    }

    @Test func `Genie backdrop follows visible icon pixels and ignores transparency`() throws {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let bitmap = unsafe CGContext(
            data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        let context = try #require(bitmap)
        let bounds = CGRect(x: 0, y: 0, width: 16, height: 16)
        context.clear(bounds)
        let empty = try #require(context.makeImage())
        #expect(ShelfPin.dominantColor(empty) == nil)
        context.setFillColor(red: 0.12, green: 0.3, blue: 0.9, alpha: 1)
        context.fill(CGRect(x: 4, y: 4, width: 8, height: 8))
        let image = try #require(context.makeImage())
        let dominant = try #require(ShelfPin.dominantColor(image))
        let color = dominant.resolve(in: EnvironmentValues())
        #expect(abs(color.red - 0.12) < 0.03)
        #expect(abs(color.green - 0.3) < 0.03)
        #expect(abs(color.blue - 0.9) < 0.03)
    }

    @Test func `Restored pins use a short local name without changing the site`() {
        let site = "www.birds.example"
        for title in [nil, "", site, "https://www.birds.example/path"] {
            let pin = ShelfPin(id: UUID(), title: title, site: site, image: nil, open: false)
            #expect(pin.name == "Birds")
            #expect(pin.initial == "B")
            #expect(pin.site == site)
        }
        let live = ShelfPin(id: UUID(), title: "Bird Atlas", site: site, image: nil, open: true)
        #expect(live.name == "Bird Atlas")
        for host in ["127.0.0.1", "[::1]:8888", "birds.example:8443", "birds.example.other"] {
            let pin = ShelfPin(id: UUID(), title: nil, site: host, image: nil, open: false)
            #expect(pin.name == host)
        }
    }

    @Test func `Untrusted captions cannot grow without limit or change the destination`() {
        let id = UUID()
        let title = "A\u{202e}B\u{0000}\nC" + String(repeating: "\u{301}", count: 5000)
        let pin = ShelfPin(id: id, title: title, site: "birds.example", image: nil, open: true)
        #expect(pin.name.unicodeScalars.count <= 64)
        #expect(pin.name.unicodeScalars.prefix(3).elementsEqual("ABC".unicodeScalars))
        #expect(pin.id == id)
        #expect(pin.site == "birds.example")
        let fallback = ShelfPin(
            id: id, title: "\r\n", site: String(repeating: "a", count: 9000), image: nil, open: false)
        #expect(fallback.name.count == 64)
        #expect(fallback.site.count == 255)
    }

    @Test func `Edge captions stay centered and inside the shelf during magnification`() {
        for width in [420.0, 640.0, 800.0] {
            let count = ShelfLayout.capacity(width: width, count: 8, tuning: .compact)
            for index in [0, count / 2, count - 1] {
                let x = ShelfLayout.center(of: index, count: count, width: width, tuning: .compact)
                for growth in [0.0, 0.5, 1.0] {
                    let row = ShelfLayout(count: count, pointer: x + 12, growth: growth, width: width, tuning: .compact)
                    let icon = row.icons[index]
                    let caption = icon.caption(in: width, limit: 340)
                    #expect(caption.center == icon.center)
                    #expect(caption.center >= caption.width / 2 && width - caption.center >= caption.width / 2)
                    #expect(caption.width >= 90 && caption.width <= 340)
                }
            }
        }
    }

    @Test(arguments: [54, 55, 112, 113, 191, 192, 193])
    func `Only thumbnails within the pixel limit reach the shelf`(side: Int) throws {
        // Passing nil asks Core Graphics to own the buffer. No caller memory is borrowed.
        let bitmap = unsafe CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        let context = try #require(bitmap)
        let image = try #require(context.makeImage())
        let pin = ShelfPin(id: UUID(), title: nil, site: "birds.example", image: image, open: true)
        #expect(IsolatedImage.fitsIcon(image) == (side <= 112))
        #expect((pin.image != nil) == (side <= 112 || side == 192))
    }
}
