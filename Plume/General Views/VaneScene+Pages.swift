import SwiftUI

/// Scenes for pages and files that couldn’t be shown.
nonisolated extension VaneScene {
    /// Vane lands between two fours as the zero.
    static var zero: [SketchLayer] {
        func four(_ x: CGFloat) -> [SketchMark] {
            [
                SketchMark.line("64 92 m 48 126 26 158 4 184 c 34 180 68 180 100 182 c", .ink, width: 15).placed(x, 0),
                SketchMark.line("72 140 m 71 172 70 204 67 236 c", .ink, width: 15).placed(x, 0),
            ]
        }
        return [
            SketchLayer([ground, .oval(240, 252, 58, 7, .shade)]), .written(four(54), delay: 0.05),
            .written(four(314), delay: 0.75),
            SketchLayer(
                Vane(gaze: CGPoint(x: 4, y: -1)).standing(240, 246, scale: 1.42), entrance: .plop(delay: 0.36)),
        ]
    }

    /// Vane has lost its tip and two bits of feather.
    ///
    /// Real feathers zip back together, and so does this one.
    static var undone: [SketchLayer] {
        let scale = 1.5
        let vane = Vane(
            gaze: CGPoint(x: 5, y: -4), mouth: .worried,
            arms: "36 -30 m 50 -34 58 -42 64 -54 c -40 -30 m -52 -34 -60 -42 -64 -54 c", hasTip: false)
        func piece(_ mark: SketchMark, x: Double, y: Double, turn: Double, delay: Double) -> SketchLayer {
            SketchLayer(
                [mark.placed(226, 264, scale: scale)],
                entrance: .springOff(from: SketchMotion(x: -x, y: -y, turn: -turn).scaled(scale), delay: delay),
                answer: .init(idle: SketchMotion(x: x, y: y, turn: turn).scaled(scale)))
        }
        return [
            SketchLayer([ground, .oval(226, 270, 92, 7, .shade)]),
            piece(Vane.tip, x: 68, y: 8, turn: 48, delay: 0.25),
        ] + vane.standing(226, 264, scale: scale) + [
            piece(
                .shape("50 -74 m 31 -69 l 51 -61 l h", .solid(0xc257d8)), x: 44, y: 34, turn: 80, delay: 0.32),
            piece(
                .shape("44 -32 m 27 -31 l 38 -23 l h", .solid(0x8a48ff)), x: -104, y: -34, turn: -60, delay: 0.4),
        ]
    }

    /// Vane spilled ink on the page and knows it.
    static var blot: [SketchLayer] {
        let page: [SketchMark] = [
            .card(CGRect(x: -143, y: -98, width: 286, height: 196), radius: 8, .paper, edge: .paperEdge),
            text("-116 -68 m 64 -68 l -116 -48 m 98 -48 l -116 -28 m 34 -28 l -116 -8 m -64 -8 l"),
        ]
        let ink = SketchPaint.solid(0x7a45ff)
        let stain: [SketchMark] = [
            .shape(
                """
                150 236 m 116 232 124 206 150 208 c 150 188 176 178 188 192 c 196 172 226 174 236 184 c \
                258 168 290 176 296 194 c 318 184 340 202 326 218 c 356 222 350 246 322 244 c \
                300 262 262 252 240 258 c 214 266 184 258 176 246 c 168 250 158 244 150 236 c h
                """, ink),
            .oval(118, 188, 9, ink), .oval(362, 196, 7, ink), .oval(346, 172, 4.5, ink), .oval(138, 166, 5, ink),
        ]
        return [
            SketchLayer([ground, .oval(240, 276, 140, 7, .shade)] + page.placed(240, 164, turned: -3)),
            SketchLayer(stain, entrance: .splash),
            SketchLayer(
                [
                    SketchLayer(
                        Vane(gaze: CGPoint(x: -5, y: -3), mouth: .worried).standing(238, 230, scale: 1.35),
                        answer: .init(active: SketchMotion(y: 3, width: 1.05, height: 0.96)))
                ], entrance: .plop()),
        ]
    }

    /// Vane stands in front of the lens, and the red light goes out.
    static var lens: [SketchLayer] {
        let vane = Vane(
            eyes: .closed, arms: "34 -36 m 52 -40 62 -50 68 -62 c -38 -36 m -54 -40 -62 -50 -68 -62 c")
        let camera: [SketchMark] = [
            ground, .oval(240, 272, 100, 7, .shade), .line("240 190 m 240 254 l", .metal, width: 12),
            .shape("198 268 m 240 240 282 268 q h", .metal, edge: .metal, width: 12), .oval(240, 122, 96, .metal),
            .oval(240, 122, 78, .solid(0x0b1b21)), .oval(240, 122, 58, .solid(0x16404a)),
            .oval(240, 40, 5.5, .solid(0x0b1b21)),
        ]
        return [
            SketchLayer(camera), SketchLayer([.oval(240, 40, 5.5, .solid(0xff4a42))], entrance: .goOut),
            SketchLayer(
                [
                    SketchLayer(
                        vane.standing(240, 232, scale: 1.42),
                        answer: .init(active: SketchMotion(x: 14, y: 10, turn: 7)))
                ], entrance: .rise(delay: 0.15)),
        ]
    }

    /// The file is torn across the middle and Vane looks out of the gap.
    static var tornFile: [SketchLayer] {
        let back = SketchMark.shape(
            """
            -104 236 m -104 166 l -80 178 l -56 158 l -30 176 l -4 156 l 24 178 l 50 160 l 76 176 l 104 160 l \
            104 236 l 104 248 92 248 q -92 248 l -104 248 -104 236 q h
            """, .paper, edge: .paperEdge
        ).placed(240, 0)
        let front: [SketchMark] =
            [
                .shape(
                    """
                    136 238 m 136 186 l 160 198 l 184 180 l 210 196 l 236 178 l 264 198 l 290 180 l 316 196 l \
                    344 182 l 344 238 l 344 250 332 250 q 148 250 l 136 250 136 238 q h
                    """, .paper, edge: .paperEdge),
                text("162 220 m 232 220 l 162 234 m 282 234 l"),
            ]
            + ([
                .shape(
                    """
                    136 32 m 136 20 148 20 q 306 20 l 344 56 l 344 104 l 316 118 l 290 102 l 264 120 l 236 100 l \
                    210 118 l 184 102 l 160 120 l 136 108 l h
                    """, .paper, edge: .paperEdge),
                .shape("306 20 m 306 44 l 306 56 318 56 q 344 56 l h", .paperShade, edge: .paperEdge),
                .line(
                    "212 48 m 190 66 l 212 84 l 262 48 m 284 66 l 262 84 l 246 42 m 228 90 l", .blend(.ocean), width: 8),
            ] as [SketchMark]).placed(-240, -60).placed(240, 60, turned: -7)
        return [
            SketchLayer([ground, .oval(240, 274, 110, 7, .shade)]), SketchLayer([back], entrance: .rise(delay: 0.15)),
            SketchLayer(
                Vane(gaze: CGPoint(x: 0, y: -5), eyes: .alarmed, mouth: .flat).standing(240, 216, scale: 1.22),
                entrance: .rise(delay: 0.2)), SketchLayer(front),
        ]
    }

    #if os(iOS)
        /// Vane sleeps in an eye mask and tells nobody anything.
        static var sleep: [SketchLayer] {
            let vane = Vane(eyes: .closed, isCurious: false)
            let mask: [SketchMark] = [
                .shape(
                    """
                    -54 -50 m -36 -64 -12 -62 1 -55 c 14 -62 38 -64 56 -50 c 54 -32 40 -24 24 -27 c \
                    12 -29 7 -38 1 -38 c -5 -38 -10 -29 -22 -27 c -38 -24 -52 -32 -54 -50 c h
                    """, .blend(.ocean)),
                .line("-54 -50 m -36 -64 -12 -62 1 -55 c 14 -62 38 -64 56 -50 c", .solid(0xffffff), width: 1.6)
                    .with(\.opacity, 0.5),
            ]
            var body = SketchLayer(vane.feathers.placed(240, 274, scale: 1.8))
            body.opacity = 0.34
            return [
                body, SketchLayer(mask.placed(240, 274, scale: 1.8), entrance: .settleDown),
                SketchLayer(vane.face.placed(240, 274, scale: 1.8) + [snore.placed(352, 70)]),
            ]
        }
    #endif

    /// The sound of sleep.
    static var snore: SketchMark {
        .line("-10 -9 m 8 -9 l -10 11 l 9 11 l 26 -38 m 38 -38 l 26 -24 l 39 -24 l", .solid(0x9d8bff), width: 5)
    }
}
