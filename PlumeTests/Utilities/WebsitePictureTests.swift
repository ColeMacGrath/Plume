import CoreGraphics
import Foundation
import ImageIO
import Synchronization
import Testing
import UniformTypeIdentifiers
import XPC

@testable import Plume

/// Sends good and harmful pictures to the separate process that decodes them.
///
/// Plume itself never decodes a website's picture. Without an answer it shows its own placeholder.
@Suite(.serialized) struct WebsitePictureTests {
    private static func png(_ width: Int, _ height: Int, noisy: Bool = false) throws -> Data {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(
            unsafe CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if noisy {
            var seed: UInt32 = 42
            for y in 0..<height {
                for x in 0..<width {
                    seed = seed &* 1_664_525 &+ 1_013_904_223
                    context.setFillColor(
                        CGColor(
                            srgbRed: CGFloat(seed >> 24) / 255, green: CGFloat((seed >> 16) & 255) / 255,
                            blue: CGFloat((seed >> 8) & 255) / 255, alpha: 1))
                    context.fill(CGRect(x: x, y: y, width: 1, height: 1))
                }
            }
        }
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
        #expect(large.width == 192 && large.height == 192)
    }

    @Test func `Custom pictures stay inside one display slot even with noisy pixels`() async throws {
        let png = try Self.png(192, 192, noisy: true)
        let raster = try #require(await IsolatedImage.pin.decode(png))
        let size = try (raster.bytes as NSData).compressed(using: .lzfse).length
        #expect(size > IsolatedImage.pinBudget)
        let fallback = try #require(await PinArtwork.thumbnail(png))
        #expect(fallback.image.width == 112 && fallback.detail?.count == 50_176 && fallback.packed == nil)
        var sizes = [Int]()
        for index in [1, 3, 5] {
            let icon = try #require(await FakeSite.artwork(index))
            #expect(icon.image.width == 192)
            sizes.append(try #require(icon.packed?.count))
        }
        Attachment.record("Calendar, maps, trains: \(sizes) bytes. Noise: \(size) bytes.", named: "Pin compression")
    }

    @Test func `A packed pin expands to exactly one lossless 192 pixel square`() async throws {
        let pixels = Data(repeating: 255, count: 192 * 192 * 4)
        let packed = try (pixels as NSData).compressed(using: .lzfse) as Data
        let result = try #require(await IsolatedImage.packedPin.decode(packed))
        #expect(result.bytes == pixels)
        #expect(result.width == 192 && result.height == 192)
        for count in [pixels.count - 1, pixels.count + 1, pixels.count * 2] {
            let invalid = try (Data(count: count) as NSData).compressed(using: .lzfse) as Data
            #expect(await IsolatedImage.packedPin.decode(invalid) == nil)
        }
        #expect(await IsolatedImage.packedPin.decode(Data([1, 2])) == nil)
        #expect(await IsolatedImage.packedPin.decode(Data(count: 50_177)) == nil)
        #expect(await IsolatedImage.packedPin.decode(packed)?.bytes == pixels)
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

    @Test func `A request that was cancelled before it began never reaches the decoder`() async throws {
        let good = try Self.png(64, 64)
        // The same picture works before and after, so an unavailable decoder can’t pass for a cancellation.
        #expect(await IsolatedImage.icon.decode(good) != nil)
        let (hold, release) = AsyncStream.makeStream(of: Void.self)
        let task = Task {
            for await _ in hold { break }
            return await IsolatedImage.icon.decode(good)
        }
        task.cancel()
        release.finish()
        #expect(await task.value == nil)
        #expect(await IsolatedImage.icon.decode(good) != nil)
    }

    #if os(macOS)
        /// The decoder has the request and answers it too late, which must end the wait once and show nothing.
        @Test(.timeLimit(.minutes(1))) @MainActor
        func `A picture that arrives after its request was cancelled is dropped`() async throws {
            let decoder = SlowDecoder()
            defer { decoder.stop() }
            let data = Data([1])
            decoder.release()
            let control = try #require(await IsolatedImage.icon.decode(data, over: try decoder.session()))
            #expect(control.width == 1 && control.height == 1 && control.bytes == SlowDecoder.pixel)
            #expect(decoder.requests == 1 && decoder.answers == 1)

            let session = try decoder.session()
            let task = Task { await IsolatedImage.icon.decode(data, over: session) }
            try await settle { decoder.requests == 2 }
            task.cancel()
            #expect(await task.value == nil)
            #expect(decoder.answers == 1, "The answer was still being held back.")
            decoder.release()
            try await settle { decoder.answers == 2 }
        }

        /// Stands in for the helper and holds each valid answer back until the test releases it.
        ///
        /// Apple allows such a listener only on the Mac. The code that asks is the same on iPhone and iPad.
        private nonisolated final class SlowDecoder: Sendable {
            static let pixel = Data([255, 0, 0, 255])
            private let counts = Mutex((requests: 0, answers: 0))
            private let gate = DispatchSemaphore(value: 0)
            private let listener = Mutex<XPCListener?>(nil)

            var requests: Int { counts.withLock { $0.requests } }
            var answers: Int { counts.withLock { $0.answers } }

            func session() throws -> XPCSession {
                let source = XPCListener(targetQueue: DispatchQueue(label: "Plume slow decoder")) { request in
                    request.accept { [self] (_: XPCDictionary) -> XPCDictionary? in
                        counts.withLock { $0.requests += 1 }
                        // This queue belongs to the test, so nothing else waits here.
                        _ = gate.wait(timeout: .now() + 20)
                        var reply = XPCDictionary()
                        reply["width"] = 1
                        reply["height"] = 1
                        reply.withUnsafeUnderlyingDictionary { dictionary in
                            unsafe Self.pixel.withUnsafeBytes { buffer in
                                if let address = buffer.baseAddress {
                                    unsafe xpc_dictionary_set_data(dictionary, "pixels", address, buffer.count)
                                }
                            }
                        }
                        counts.withLock { $0.answers += 1 }
                        return reply
                    }
                }
                listener.withLock { $0 = source }
                return try XPCSession(endpoint: source.endpoint)
            }

            func release() { gate.signal() }

            func stop() {
                gate.signal()
                listener.withLock { $0?.cancel() }
            }
        }
    #endif
}
