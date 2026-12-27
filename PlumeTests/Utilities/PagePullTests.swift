#if os(macOS)
    import AppKit
    import Testing
    @testable import Plume

    /// Moves two made-up fingers over a page.
    ///
    /// A real trackpad is the only way to see the whole gesture.
    @MainActor struct PagePullTests {
        private let pull = PagePull()

        /// Starts at the page's top, and takes the page's answer.
        private func start(answer: Bool? = true) throws -> Int {
            #expect(pull.move(by: .zero, phase: .began, at: 10) == nil)
            let number = try #require(pull.move(by: CGSize(width: 0, height: 5), phase: .changed, at: 10.01))
            if let answer { pull.answer(answer, to: number) }
            return number
        }

        @Test(arguments: [(139.0, 1.0, false), (140, 1, true), (200, 1, true), (200, 0.24, false), (140, 0.25, true)])
        func `Only a long and slow enough pull loads the page again`(
            distance: Double, seconds: Double, loads: Bool
        ) throws {
            var count = 0
            pull.reload = { count += 1 }
            _ = try start()
            _ = pull.move(by: CGSize(width: 0, height: distance), phase: .changed, at: 10.1)
            #expect(pull.isArmed == (distance >= 140))
            _ = pull.move(by: .zero, phase: .ended, at: 10 + seconds)
            #expect(count == (loads ? 1 : 0) && pull.distance == 0)
        }

        @Test(arguments: [CGSize(width: 5, height: 0), CGSize(width: 4, height: 7), CGSize(width: 0, height: -5)])
        func `The first four points decide, and anything but down is ordinary scrolling`(first: CGSize) {
            pull.reload = { Issue.record("The page must not load again") }
            _ = pull.move(by: .zero, phase: .began, at: 0)
            #expect(pull.move(by: CGSize(width: 0, height: 0), phase: .changed, at: 0.01) == nil)
            #expect(pull.move(by: first, phase: .changed, at: 0.02) == nil)
            #expect(pull.move(by: CGSize(width: 0, height: 300), phase: .changed, at: 0.5) == nil)
            #expect(pull.distance == 0)
            _ = pull.move(by: .zero, phase: .ended, at: 1)
        }

        @Test func `Moving back up disarms it`() throws {
            pull.reload = { Issue.record("The page must not load again") }
            _ = try start()
            _ = pull.move(by: CGSize(width: 0, height: 400), phase: .changed, at: 10.2)
            #expect(pull.distance == 1.2)
            _ = pull.move(by: CGSize(width: 0, height: -300), phase: .changed, at: 10.6)
            #expect(!pull.isArmed && pull.distance > 0)
            _ = pull.move(by: .zero, phase: .ended, at: 11)
        }

        @Test(arguments: [NSEvent.Phase.cancelled, .ended])
        func `Nothing loads without the page's answer or after a cancelled gesture`(end: NSEvent.Phase) throws {
            pull.reload = { Issue.record("The page must not load again") }
            _ = try start(answer: end == .cancelled ? true : nil)
            _ = pull.move(by: CGSize(width: 0, height: 300), phase: .changed, at: 10.5)
            #expect(pull.isArmed == (end == .cancelled))
            _ = pull.move(by: .zero, phase: end, at: 11)
            #expect(pull.distance == 0)
        }

        @Test func `An answer to an older question changes nothing`() throws {
            pull.reload = { Issue.record("The page must not load again") }
            let old = try start(answer: nil)
            let new = try start(answer: nil)
            #expect(new != old)
            pull.answer(true, to: old)
            _ = pull.move(by: CGSize(width: 0, height: 300), phase: .changed, at: 10.5)
            #expect(pull.distance == 0)
            pull.answer(false, to: new)
            _ = pull.move(by: CGSize(width: 0, height: 300), phase: .changed, at: 10.6)
            #expect(pull.distance == 0)
            _ = pull.move(by: .zero, phase: .ended, at: 11)
            pull.answer(true, to: new)
            #expect(pull.distance == 0)
        }

        @Test func `Coasting and a page that can't load again never start a pull`() {
            #expect(pull.move(by: CGSize(width: 0, height: 300), phase: [], at: 0) == nil)
            #expect(pull.move(by: .zero, phase: .began, at: 0) == nil)
            #expect(pull.move(by: CGSize(width: 0, height: 300), phase: .changed, at: 1) == nil)
            #expect(pull.distance == 0)
        }

        /// A mouse wheel sends no phases, so it never gets here with one.
        ///
        /// Its events also have no exact distance.
        @Test func `A plain wheel never pulls`() throws {
            pull.reload = { Issue.record("The page must not load again") }
            let source = try #require(
                CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: 30, wheel2: 0, wheel3: 0))
            let event = try #require(NSEvent(cgEvent: source))
            #expect(!event.hasPreciseScrollingDeltas)
            #expect(pull.follow(event) == nil && pull.distance == 0)
        }
    }
#endif
