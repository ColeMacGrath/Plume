import Foundation
import Testing
@testable import Plume

/// Checks threshold routing without invoking hardware.
@MainActor struct AlignmentFeedbackTests {
    @Test func `Spread requests a tap before lift and can still reverse without selecting`() {
        var feedback = AlignmentFeedback()
        let samples: [CGFloat] = [.nan, .infinity, 1, 1.12, 1.13, 1.3, 1, 1.25, 1.08]
        let taps = samples.filter { feedback.spreading($0) }
        #expect(taps == [1.13])
        #expect(!AlignmentFeedback.opensCard(1.08))
        #expect(AlignmentFeedback.opensCard(1.13))
        #expect(!AlignmentFeedback.opensCard(.infinity))

        // SwiftUI resets the gesture state on cancellation or lift.
        var next = AlignmentFeedback()
        let crossed = next.spreading(1.25)
        #expect(crossed)
    }

    @Test func `A pinch can cross and reverse but can request only one tap`() {
        var feedback = AlignmentFeedback()
        let below = feedback.crossing(0.49, ended: false)
        #expect(!below)
        let first = feedback.crossing(0.5, ended: false)
        #expect(first)
        let reversal = feedback.crossing(0.3, ended: false)
        #expect(!reversal)
        let finish = feedback.crossing(0.8, ended: true)
        #expect(!finish)
        let cancelled = feedback.crossing(0, ended: true)
        #expect(!cancelled)
        let invalid = feedback.crossing(.nan, ended: true)
        #expect(!invalid)
        let next = feedback.crossing(1, ended: true)
        #expect(next)
    }
}
