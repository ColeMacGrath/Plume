import SwiftUI
import Testing
@testable import Plume

#if os(macOS)
    import AppKit
#endif

/// Checks that a question can’t be agreed to in its first moment, whatever the window looks like.
@MainActor struct AnswerDelayTests {
    @Observable final class Record {
        var ready = false
    }

    private struct Probe: View {
        let record: Record
        @Environment(\.acceptsAnswers) private var accepts

        var body: some View {
            Text(verbatim: "Question").onChange(of: accepts, initial: true) { record.ready = accepts }
        }
    }

    #if os(macOS)
        /// Without glass motion the card appears at once, as in Split View, Reduce Transparency and Increase Contrast.
        @Test func `A question waits before it accepts a yes`() async throws {
            let record = Record()
            let card = QuestionCard { Probe(record: record) }.environment(\.appearsActive, true)
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 400, height: 200), styleMask: .borderless, backing: .buffered,
                defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            let start = ContinuousClock.now
            window.contentView = NSHostingView(rootView: card)
            window.orderFrontRegardless()
            while !record.ready, start.duration(to: .now) < .seconds(5) { try await Task.sleep(for: .milliseconds(5)) }
            try #require(record.ready)
            #expect(start.duration(to: .now) >= Theme.answerDelay)
        }
    #endif

    #if os(macOS)
        /// Leaving the wait out by mistake must show at once, not open a hole.
        @Test func `A question without the wait can’t be agreed to`() async throws {
            let record = Record()
            record.ready = true
            let host = NSHostingView(rootView: Probe(record: record).environment(\.appearsActive, true))
            host.frame = NSRect(x: 0, y: 0, width: 400, height: 200)
            host.layoutSubtreeIfNeeded()
            for _ in 0..<100 where record.ready { try await Task.sleep(for: .milliseconds(10)) }
            #expect(!record.ready)
        }
    #endif

    #if os(macOS)
        @Test func `An inactive window never accepts a yes`() async throws {
            let record = Record()
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 400, height: 200), styleMask: .borderless, backing: .buffered,
                defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            window.contentView = NSHostingView(
                rootView: QuestionCard { Probe(record: record) }.environment(\.appearsActive, false))
            window.orderFrontRegardless()
            try await Task.sleep(for: Theme.answerDelay + .milliseconds(300))
            #expect(!record.ready)
        }
    #endif
}
