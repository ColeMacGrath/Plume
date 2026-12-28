import SwiftUI

/// The feather that appears when a page can’t.
///
/// Vane stands with the middle of its base at zero, about 108 points wide and 129 tall, and looks the same in light
/// and dark.
nonisolated struct Vane {
    /// The shape of both eyes.
    enum Eyes {
        /// Wide awake.
        case open
        /// Larger, with small pupils.
        case alarmed
        /// One curved line each.
        case closed
    }

    /// The line of the mouth.
    enum Mouth: String {
        /// Content.
        case smile = "-10 -28 m -3 -20 4 -28 q"
        /// Neither happy nor sad.
        case flat = "-9 -25 m 3 -25 l"
        /// Unsure.
        case worried = "-13 -24 m -9 -29 -5 -24 q -1 -19 3 -24 q"
        /// Unhappy.
        case sad = "-9 -22 m -3 -28 3 -22 q"
        /// Startled.
        case gasp =
            "-3 -28 m -5.2 -28 -7 -25.7 -6.9 -23 c -6.9 -20.2 -5.1 -18 -3 -18 c -0.8 -18 1 -20.2 1 -23 c 1.1 -25.7 -0.7 -28 -2.9 -28 c h"
    }

    /// The position of the pupils from the middle of each eye.
    var gaze = CGPoint.zero
    /// The shape of the eyes.
    var eyes = Eyes.open
    /// The line of the mouth.
    var mouth = Mouth.smile
    /// The outline of both arms, or nil while they rest.
    var arms: String?
    /// Whether the orange tip is still attached.
    var hasTip = true
    /// Whether the pupils follow the pointer.
    ///
    /// They stay on the subject of a warning.
    var isCurious = true

    /// Everything except open eyes, back to front.
    var body: [SketchMark] {
        (arms.map { [.line($0, .solid(0x7a45ff), width: 10)] } ?? []) + feathers + [
            .oval(-31, -31, 6.5, 4, .solid(0xff5f86)).with(\.opacity, 0.6),
            .oval(25, -31, 6.5, 4, .solid(0xff5f86)).with(\.opacity, 0.6),
        ] + face
    }

    /// The quill, tip and body without arms or a face.
    var feathers: [SketchMark] {
        [.line("-10 -12 m -19 3 l", .solid(0xff4a6e), width: 7)] + (hasTip ? [Self.tip] : []) + [
            .shape(
                """
                -10 -8 m -44 -12 -56 -42 -46 -68 c -36 -94 2 -98 38 -112 c 48 -96 51 -84 50 -74 c 31 -69 l 51 -61 l \
                52 -49 49 -39 44 -32 c 27 -31 l 38 -23 l 26 -10 8 -6 -10 -8 c h
                """, .blend(.plumage)),
            .line("-10 -10 m 2 -14 10 -18 16 -24 c 26 -78 m 32 -88 36 -98 38 -110 c", .solid(0xffffff), width: 3)
                .with(\.opacity, 0.5),
            .line("-39 -52 m -39 -66 -32 -76 -20 -82 c", .solid(0xffffff), width: 5).with(\.opacity, 0.4),
        ]
    }

    /// The mouth and closed eyes.
    var face: [SketchMark] {
        let lids: [SketchMark] =
            eyes == .closed
            ? Self.sockets.map { .line("-8 0 m 0 7 8 0 q", .solid(0xffffff), width: 3.6).placed($0.x, $0.y) } : []
        let line = SketchMark.line(mouth.rawValue, .solid(0xffffff), width: 3)
        return lids + [mouth == .gasp ? line.with(\.fill, .solid(0xffffff)) : line]
    }

    /// The orange tip on its own.
    static var tip: SketchMark {
        .shape("-34 -70 m -30 -98 -4 -112 40 -126 c 38 -108 34 -98 26 -88 c h", .blend(.tip))
    }

    /// Places Vane in a drawing with everything that never moves against its body.
    ///
    /// - Parameters:
    ///   - x: The horizontal middle of the base.
    ///   - y: The bottom of the base.
    ///   - scale: The size.
    ///   - behind: Marks behind Vane.
    ///   - front: Marks in front of Vane that don’t reach the eyes.
    /// - Returns: The body and the open eyes, as separate layers.
    func standing(
        _ x: CGFloat, _ y: CGFloat, scale: CGFloat, behind: [SketchMark] = [], front: [SketchMark] = []
    ) -> [SketchLayer] {
        [SketchLayer(behind + body.placed(x, y, scale: scale) + front)] + look(x, y, scale: scale)
    }

    /// The open eyes, which blink once.
    ///
    /// - Parameters:
    ///   - x: The horizontal middle of the base.
    ///   - y: The bottom of the base.
    ///   - scale: The size.
    /// - Returns: One layer, or none for closed eyes.
    func look(_ x: CGFloat, _ y: CGFloat, scale: CGFloat) -> [SketchLayer] {
        guard eyes != .closed else { return [] }
        let isAlarmed = eyes == .alarmed
        let whites = Self.sockets.map {
            SketchMark.oval($0.x, $0.y, isAlarmed ? 10.5 : 9, isAlarmed ? 13 : 11, .solid(0xffffff))
        }
        let pupils = Self.sockets.flatMap {
            [
                SketchMark.oval($0.x + gaze.x, $0.y + gaze.y, isAlarmed ? 4 : 5, .solid(0x0b1b21)),
                SketchMark.oval($0.x + gaze.x + 1.6, $0.y + gaze.y - 1.8, 1.5, .solid(0xffffff)),
            ]
        }
        var sight = SketchLayer(pupils.placed(x, y, scale: scale))
        sight.watches = isCurious
        return [SketchLayer([SketchLayer(whites.placed(x, y, scale: scale)), sight], entrance: .blink)]
    }

    private static let sockets = [CGPoint(x: -17, y: -46), CGPoint(x: 11, y: -46)]
}
