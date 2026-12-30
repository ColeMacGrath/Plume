import Testing
@testable import Plume

/// Covers the taps that open the feather game from Settings.
struct SecretTapsTests {
    @Test func `Only the fifth tap counts, and the first two show nothing`() {
        var taps = SecretTaps()
        var opened: [Bool] = [], left: [Int?] = []
        for _ in 0..<6 {
            opened.append(taps.tap())
            left.append(taps.left)
        }
        #expect(opened == [false, false, false, false, true, false])
        #expect(left == [nil, nil, 2, 1, nil, nil])
        #expect(taps.count == 1)
    }

    @Test func `A pause starts over`() {
        var taps = SecretTaps()
        for _ in 0..<4 { _ = taps.tap() }
        taps.reset()
        #expect(taps == SecretTaps())
        let isLast = taps.tap()
        #expect(!isLast)
    }
}
