import CoreGraphics
import Foundation
import Testing
@testable import Plume

/// Checks when a dragged pin moves, leaves the shelf and turns into a cloud.
struct ShelfLiftTests {
    private let tuning = ShelfTuning.compact
    private let page = CGRect(x: -200, y: -500, width: 1200, height: 700)
    // Five pins of 62 points with gaps of 14, and seven points of glass on both sides.
    private let plate = CGRect(x: 210, y: 24, width: 380, height: 76)

    private func lifted(_ index: Int) -> ShelfLift {
        let center = CGPoint(x: 248 + Double(index) * 76, y: 62)
        let pins = (0..<5).map { _ in UUID() }
        return ShelfLift(
            id: pins[index], page: pins, origin: index, center: center, pointer: CGPoint(x: center.x + 9, y: 70))
    }

    @discardableResult
    private func move(_ lift: inout ShelfLift, to x: Double, _ y: Double) -> Bool {
        lift.follow(CGPoint(x: x + 9, y: y + 8), count: 5, plate: plate, bounds: page, tuning: tuning)
    }

    @Test func `A pin keeps its place under the pointer until it reaches another one`() {
        var lift = lifted(1)
        let picked = move(&lift, to: 340, 60)
        #expect(!picked && lift.slot == 1 && lift.center == CGPoint(x: 340, y: 60))
        let moved = move(&lift, to: 440, 60)
        #expect(moved && lift.slot == 3)
        #expect((0..<5).filter { $0 != 1 }.map { lift.place(of: $0) } == [0, 1, 2, 4])
        move(&lift, to: 212, 60)
        #expect(lift.slot == 0)
        #expect((0..<5).filter { $0 != 1 }.map { lift.place(of: $0) } == [1, 2, 3, 4])
    }

    @Test func `Only a clear pull away from the glass removes a pin, and an unsteady hand never flickers`() {
        var lift = lifted(2)
        move(&lift, to: 400, 24 - 43)
        #expect(!lift.removing)
        let left = move(&lift, to: 400, 24 - 44)
        #expect(left && lift.removing)
        #expect((0..<5).filter { $0 != 2 }.map { lift.place(of: $0) } == [0, 1, 2, 3])
        move(&lift, to: 400, 24 - 40)
        #expect(lift.removing)
        move(&lift, to: 400, 24 - 27)
        #expect(!lift.removing && lift.slot == 2)
        // The same rule holds beside the plate.
        move(&lift, to: 210 - 44, 60)
        #expect(lift.removing)
    }

    /// Another window can change the shelf while a pin is in the air.
    ///
    /// Its places then point at other pins.
    @Test func `A drag ends without an effect once the shelf changed`() {
        let lift = lifted(2)
        let pins = lift.page
        #expect(lift.fits(pins))
        #expect(!lift.fits(pins.filter { $0 != lift.id }))
        #expect(!lift.fits([pins[1], pins[0], pins[2], pins[3], pins[4]]))
        #expect(!lift.fits(pins + [UUID()]))
        #expect(!lift.fits(Array(pins.prefix(3))) && !lift.fits([]))
        #expect(!lift.fits(pins.dropLast() + [UUID()]))
    }

    @Test func `A held pin stays on the page and ignores positions that aren’t numbers`() {
        var lift = lifted(0)
        move(&lift, to: 9000, -9000)
        #expect(lift.center == CGPoint(x: 965, y: -465) && lift.removing)
        let before = lift
        let moved = lift.follow(
            CGPoint(x: CGFloat.nan, y: 0), count: 5, plate: plate, bounds: page, tuning: tuning)
        #expect(!moved && lift == before)
        lift = lifted(0)
        let tiny = lift.follow(
            CGPoint(x: 10, y: 10), count: 5, plate: plate, bounds: CGRect(x: 0, y: 0, width: 20, height: 10),
            tuning: tuning)
        #expect(tiny && lift.center == CGPoint(x: 10, y: 5))
    }

    @Test func `The cloud starts whole, breaks up and leaves nothing behind`() {
        func spread(_ puff: Puff) -> Float {
            stride(from: 0, to: puff.pieces.count, by: 4)
                .filter { puff.pieces[$0 + 2] > 0 }
                .map { hypot(puff.pieces[$0], puff.pieces[$0 + 1]) }.max() ?? 0
        }
        func area(_ puff: Puff) -> Float {
            stride(from: 2, to: puff.pieces.count, by: 4).reduce(0) { $0 + puff.pieces[$1] * puff.pieces[$1] }
        }
        let steps = (0...50).map { Puff(progress: Double($0) / 50) }
        #expect(steps.allSatisfy { $0.pieces.count == Puff.count * 4 && $0.pieces.allSatisfy(\.isFinite) })
        #expect(steps[0].icon == 1 && steps[8].icon == 0)
        #expect(spread(steps[35]) > 1.4 * spread(steps[5]))
        #expect(area(steps[40]) < 0.2 * area(steps[8]))
        #expect(area(steps[50]) == 0 && steps[50].opacity == 0)
        // Every piece stays inside the square that is drawn, with room for its shadow.
        for puff in steps {
            for piece in stride(from: 0, to: puff.pieces.count, by: 4) {
                let reach = max(abs(puff.pieces[piece]), abs(puff.pieces[piece + 1])) + puff.pieces[piece + 2] * 1.1
                #expect(puff.pieces[piece + 2] == 0 || reach < Float(Puff.reach) - 0.15)
            }
        }
        #expect(Puff(progress: -3) == Puff(progress: 0) && Puff(progress: .nan) == Puff(progress: 1))
        #expect(Puff(progress: 0.5).scaled(by: 10)[3] == Puff(progress: 0.5).pieces[3])
        #expect(Puff(progress: 0.5).scaled(by: 10)[0] == Puff(progress: 0.5).pieces[0] * 10)
    }
}
