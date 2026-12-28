import CoreGraphics
import Foundation
import Testing
@testable import Plume

#if os(macOS)
    import AppKit
#endif

/// Exercises temporary document lifetime and the boundary between preview and ordinary browsing.
@MainActor struct PeekTests {
    @Test func `Dismissal stops the underlying page and rejects late success`() throws {
        let address = try #require(AddressInput.destination("paper.example"))
        let page = FakePage()
        let model = PeekModel(link: PreviewLink(address: address, point: .zero), scripts: nil, engine: page)
        _ = model.open()
        let callback = try #require(page.report)
        page.status.location = .web(address, secure: false)
        callback(true)
        #expect(model.destination == nil)
        page.status.location = .web(address, secure: true)
        #expect(model.destination == address)
        page.status.canAnswer = { true }
        #expect(!page.status.canAnswerDevice)
        #expect(page.status.fullScreenSite(at: address.url) == nil)
        model.close()
        callback(true)
        _ = model.open()
        #expect(model.closed && model.destination == nil)
        #expect(page.report == nil)
    }

    #if os(macOS)
        @Test func `Closing the source removes only its own pending links`() throws {
            let queue = MiniLinks()
            let first = UUID()
            let second = UUID()
            let one = try #require(AddressInput.destination("one.example"))
            let two = try #require(AddressInput.destination("two.example"))
            #expect(queue.enqueue(one, owner: first, scripts: nil) { _, _ in false })
            #expect(queue.enqueue(two, owner: second, scripts: nil) { _, _ in false })
            let original = try #require(queue.current)
            queue.clear(first)
            #expect(original.closed)
            #expect(queue.current?.link.address == two)
            queue.clear()
            #expect(queue.current == nil)
        }
    #endif

    #if os(macOS)
        @Test func `Incoming requests cannot create an unbounded queue`() throws {
            let queue = MiniLinks()
            let link = try #require(AddressInput.destination("one.example"))
            for _ in 0..<16 {
                #expect(queue.enqueue(link, owner: UUID(), scripts: nil) { _, _ in false })
            }
            #expect(!queue.enqueue(link, owner: UUID(), scripts: nil) { _, _ in false })
            queue.clear()
        }
    #endif
}
