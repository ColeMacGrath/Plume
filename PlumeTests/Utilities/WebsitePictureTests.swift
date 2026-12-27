import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import Plume

/// Sends good and harmful pictures to the separate process that decodes them.
///
/// Plume itself never decodes a website's picture. Without an answer it shows its own placeholder.
@Suite(.serialized) struct WebsitePictureTests {
    private static func png(_ width: Int, _ height: Int) throws -> Data {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(
            unsafe CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let picture = try #require(context.makeImage())
        let data = NSMutableData()
        let target = try #require(
            CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(target, picture, nil)
        try #require(CGImageDestinationFinalize(target))
        return data as Data
    }

    @Test func `A good picture comes back as plain pixels within its limit`() async throws {
        let icon = try #require(await IsolatedImage.icon.decode(try Self.png(64, 32)))
        #expect(icon.width <= IsolatedImage.iconSide && icon.height <= IsolatedImage.iconSide)
        #expect(icon.bytes.count == icon.width * icon.height * 4)
        #expect(icon.bytes.prefix(4) == Data([255, 0, 0, 255]))
        let large = try #require(await IsolatedImage.pin.image(try Self.png(600, 300)))
        #expect(large.width == IsolatedImage.iconSide && large.height == IsolatedImage.iconSide)
    }

    @Test func `A damaged, huge or missing picture has no answer, and the next good one still works`() async throws {
        let good = try Self.png(64, 64)
        var damaged = good
        damaged.replaceSubrange(40..<damaged.count, with: Data(repeating: 0xFF, count: damaged.count - 40))
        for data in [
            damaged, Data(good.prefix(30)), Data("<svg onload='x'/>".utf8), Data(), try Self.png(513, 4),
            good + Data(count: 49_152),
        ] {
            #expect(await IsolatedImage.icon.decode(data) == nil)
        }
        #expect(await IsolatedImage.icon.decode(good) != nil)
    }

    @Test func `A cancelled request ends without a picture`() async throws {
        let good = try Self.png(64, 64)
        let task = Task { await IsolatedImage.icon.decode(good) }
        task.cancel()
        #expect(await task.value == nil)
    }
}
