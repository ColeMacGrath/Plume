import Foundation
import Testing
@testable import Plume

/// Exercises the display cadence independently of the progress timer or network.
struct DownloadRateTests {
    @Test func `Half-second bursts settle into a three-interval average and stalls reach zero`() {
        var speed = DownloadRate()
        let start = ContinuousClock.now
        #expect(speed.sample(0, at: start) == nil)
        #expect(speed.sample(10, at: start + .milliseconds(500)) == nil)
        #expect(speed.sample(40, at: start + .seconds(1)) == 40)
        #expect(speed.sample(105, at: start + .milliseconds(1500)) == 40)
        #expect(speed.sample(120, at: start + .seconds(2)) == 60)
        #expect(speed.sample(120, at: start + .seconds(3)) == 40)
        #expect(speed.sample(120, at: start + .seconds(4)) == 27)
        #expect(speed.sample(120, at: start + .seconds(5)) == 0)
        #expect(speed.sample(210, at: start + .seconds(6)) == 30)
    }

    @Test func `Delayed progress updates use elapsed time and unavailable counts discard the window`() {
        var speed = DownloadRate()
        let start = ContinuousClock.now
        #expect(speed.sample(100, at: start) == nil)
        #expect(speed.sample(300, at: start + .seconds(2)) == 100)
        #expect(speed.sample(700, at: start + .seconds(3)) == 200)
        #expect(speed.sample(720, at: start + .milliseconds(3100)) == 200)
        #expect(speed.sample(710, at: start + .milliseconds(3200)) == nil)
        #expect(speed.sample(730, at: start + .milliseconds(4200)) == 20)
        #expect(speed.sample(nil, at: start + .seconds(5)) == nil)
        #expect(speed.sample(-1, at: start + .seconds(6)) == nil)
        #expect(speed.sample(800, at: start + .seconds(7)) == nil)
        #expect(speed.sample(950, at: start + .seconds(8)) == 150)
    }
}
