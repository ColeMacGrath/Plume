import SwiftUI

/// Scenes for places that are still empty.
nonisolated extension VaneScene {
    /// Vane stands in an empty tray and looks up.
    static var tray: [SketchLayer] {
        let vane = Vane(
            gaze: CGPoint(x: 1, y: -5), arms: "34 -36 m 52 -40 62 -50 68 -62 c -38 -36 m -54 -40 -62 -50 -68 -62 c")
        let front = SketchMark.shape(
            """
            112 206 m 186 206 l 196 206 198 212 201 220 c 205 231 212 234 222 234 c 258 234 l 268 234 275 231 279 220 c \
            282 212 284 206 294 206 c 368 206 l 368 254 l 368 266 360 274 348 274 c 132 274 l 120 274 112 266 112 254 c h
            """, .paper, edge: .paperEdge)
        let back = SketchMark.shape(
            "112 206 m 134 176 l 346 176 l 368 206 l 368 240 l 112 240 l h", .paperShade, edge: .paperEdge)
        return [
            SketchLayer([ground, .oval(240, 278, 138, 7, .shade), back]),
            SketchLayer(vane.standing(240, 236, scale: 1.22), entrance: .rise()), SketchLayer([front]),
        ]
    }

    /// Vane fills the gap between books.
    static var shelf: [SketchLayer] {
        func book(_ x: CGFloat, width: CGFloat, height: CGFloat, _ paint: SketchPaint) -> [SketchMark] {
            [
                .card(CGRect(x: x, y: 250 - height, width: width, height: height), radius: 5, paint),
                .card(CGRect(x: x, y: 262 - height, width: width, height: 5), radius: 0, .solid(0xffffff))
                    .with(\.opacity, 0.35),
            ]
        }
        let leaning = book(0, width: 28, height: 124, .sun).map { $0.placed(0, -250) }.placed(330, 250, turned: 13)
        let books =
            book(96, width: 34, height: 128, .blend(.teal)) + book(134, width: 24, height: 104, .pencil)
            + book(162, width: 30, height: 140, .blend(.ocean)) + leaning
        let board: [SketchMark] = [
            .card(CGRect(x: 72, y: 250, width: 336, height: 14), radius: 7, .paper, edge: .paperEdge)
        ]
        return [SketchLayer([ground] + books + board)]
            + [
                SketchLayer(
                    Vane(gaze: CGPoint(x: -5, y: -2)).standing(256, 247, scale: 1.12), entrance: .plop())
            ]
    }

    #if os(macOS)
        /// Vane holds a piece, and the place beside it is still free.
        static var missingPiece: [SketchLayer] {
            let outline = """
                0 0 m 30 0 l 20 -24 60 -24 50 0 c 80 0 l 80 30 l 104 20 104 60 80 50 c 80 80 l 0 80 l \
                0 50 l 24 60 24 20 0 30 c h
                """
            let piece = SketchMark.shape(outline, .blend(.teal))
            let gap = SketchMark.shape(outline, .paperShade, edge: .pencil, width: 3).with(\.dash, [9, 8])
            let vane = Vane(
                gaze: CGPoint(x: 5, y: -2), arms: "36 -30 m 46 -28 50 -24 54 -18 c -36 -30 m -48 -34 -56 -42 -60 -52 c")
            return [SketchLayer([ground, .oval(236, 270, 150, 7, .shade), gap.placed(48, 184)])]
                + vane.standing(230, 266, scale: 1.2) + [SketchLayer([piece.placed(314, 184)], entrance: .fly)]
        }

        #if !PLUME_STORE
            /// Vane sits on an address field until the assistant asks for a page.
            ///
            /// - Parameter isAsleep: Whether browsing is paused.
            /// - Returns: The parts from back to front.
            static func seat(isAsleep: Bool) -> [SketchLayer] {
                let vane = Vane(
                    gaze: CGPoint(x: 4, y: -2), eyes: isAsleep ? .closed : .open, mouth: isAsleep ? .smile : .flat)
                let field: [SketchMark] = [
                    ground, .oval(240, 280, 140, 6, .shade),
                    .card(CGRect(x: 106, y: 226, width: 268, height: 48), radius: 24, .paper, edge: .paperEdge),
                    .oval(134, 250, 9, .pencil), text("156 250 m 262 250 l"),
                ]
                let sound = isAsleep ? [SketchLayer([snore.placed(330, 104)], entrance: .appear)] : []
                return [SketchLayer(field)] + [SketchLayer(vane.standing(240, 232, scale: 1.3), entrance: .plop())]
                    + sound
            }
        #endif
    #else
        /// Vane searches with a magnifying glass.
        static var lookout: [SketchLayer] {
            let vane = Vane(
                gaze: CGPoint(x: -5, y: -1), mouth: .flat, arms: "-34 -32 m -50 -34 -62 -40 -72 -46 c")
            return [SketchLayer([ground, .oval(262, 270, 110, 7, .shade)])]
                + vane.standing(296, 266, scale: 1.25, front: magnifier.placed(-94, -58).placed(296, 266, scale: 1.25))
        }
    #endif
}
