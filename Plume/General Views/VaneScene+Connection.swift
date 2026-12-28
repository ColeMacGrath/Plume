import SwiftUI

/// Scenes for connections that failed or shouldn’t happen.
nonisolated extension VaneScene {
    /// HTTP is a postcard: whoever carries it can read it.
    static var postcard: [SketchLayer] {
        let vane = Vane(
            gaze: CGPoint(x: -4, y: -6), eyes: .alarmed, mouth: .worried,
            arms: "-36 -34 m -52 -40 -60 -50 -64 -62 c -34 -18 m -50 -16 -60 -18 -70 -24 c", isCurious: false)
        let card: [SketchMark] =
            [
                .card(CGRect(x: -152, y: -84, width: 304, height: 168), radius: 8, .paper, edge: .paperEdge),
                text("10 -66 m 10 66 l", width: 2),
            ] + postage.placed(122, -46, turned: 2) + [
                text("34 -6 m 126 -6 l 34 16 m 126 16 l 34 38 m 94 38 l", width: 3),
                text(
                    """
                    -132 -52 m -126 -62 -121 -52 q -116 -42 -110 -52 q -104 -62 -99 -52 q -94 -42 -88 -52 q \
                    -82 -62 -77 -52 q -72 -42 -66 -52 q -132 -30 m -126 -39 -121 -30 q -116 -21 -110 -30 q \
                    -104 -39 -99 -30 q -94 -21 -88 -30 q -82 -39 -77 -30 q -72 -21 -66 -30 q -60 -39 -55 -30 q \
                    -50 -21 -44 -30 q
                    """, .ink, width: 3.4),
                SketchMark.ring(0, 0, 19, .blend(.ember), width: 9).placed(-96, 24),
                SketchMark.line("19 0 m 80 0 l 80 17 l 58 0 m 58 14 l", .blend(.ember), width: 9).placed(-96, 24),
            ]
        return [
            SketchLayer([ground, .oval(240, 274, 140, 7, .shade)]),
            stranger(0, x: 136, top: 44, delay: 0.35), stranger(1, x: 224, top: 18, delay: 0.5),
            stranger(2, x: 312, top: 38, delay: 0.65),
        ] + vane.standing(404, 272, scale: 0.9, behind: card.placed(232, 184, turned: -3))
    }

    private static func stranger(_ number: Int, x: CGFloat, top: CGFloat, delay: Double) -> SketchLayer {
        let shape = Path(
            roundedRect: CGRect(x: x - 30, y: top, width: 60, height: 170 - top),
            cornerRadii: RectangleCornerRadii(topLeading: 30, topTrailing: 30), style: .circular)
        let eyes = [x - 9, x + 13].flatMap {
            [
                SketchMark.oval($0, top + 27, 8, 9, .solid(0xffffff)),
                SketchMark.oval($0 + 1, top + 32, 4.2, .solid(0x0b1b21)),
            ]
        }
        return SketchLayer([SketchMark(path: shape, fill: .stranger(number))] + eyes, entrance: .peek(delay: delay))
    }

    /// Still water under a paper boat.
    ///
    /// The ripples look like a Wi-Fi symbol.
    static var boat: [SketchLayer] {
        let vane = Vane(gaze: CGPoint(x: 2, y: -5), mouth: .flat, arms: "34 -34 m 52 -44 58 -66 57 -92 c")
        let sail = SketchMark.shape("144 204 m 190 150 l 236 204 l h", .paperShade, edge: .paperEdge)
        let hull: [SketchMark] = [
            .shape("96 196 m 190 214 l 284 196 l 244 248 l 136 248 l h", .paper, edge: .paperEdge),
            .shape("190 214 m 136 248 l 244 248 l h", .paperShade),
        ]
        let sea: [SketchMark] = [
            .oval(366, 172, 50, .sun).with(\.window, Path(CGRect(x: 300, y: 100, width: 140, height: 90))),
            .shape("22 190 m 458 190 l 470 236 404 280 240 282 c 76 280 10 236 22 190 c h", .wash),
            text("328 202 m 404 202 l 340 216 m 392 216 l 352 230 m 380 230 l", .sun, width: 6).with(\.opacity, 0.6),
        ]
        let ripples = [(104.0, 12.0, 0.75, 0.25), (136, 20, 0.4, 0.37), (168, 29, 0.2, 0.49)].map {
            SketchLayer(
                [SketchMark.ring(190, 246, $0.0, $0.1, .accent, width: 2.5).with(\.opacity, $0.2)],
                entrance: .ripple(delay: $0.3))
        }
        return [SketchLayer(sea)] + ripples + [
            SketchLayer(
                [
                    SketchLayer(
                        vane.standing(190, 218, scale: 1.12, behind: [sail], front: hull),
                        answer: .init(active: SketchMotion(x: 16, y: -3, turn: -3)))
                ], entrance: .drift)
        ]
    }

    /// A letter that came back with a red stamp.
    static var returnedLetter: [SketchLayer] {
        let envelope: [SketchMark] =
            [
                .card(CGRect(x: -131, y: -75, width: 262, height: 150), radius: 12, .paper, edge: .paperEdge),
                text("22 12 m 108 12 l 22 31 m 108 31 l 22 50 m 74 50 l", .pencil),
                text("-112 -52 m -58 -52 l -112 -39 m -78 -39 l"),
            ] + postage.placed(98, -40, turned: 3)
        let stamp: [SketchMark] = [
            .card(CGRect(x: -62, y: -25, width: 124, height: 50), radius: 9, nil, edge: .warning, width: 4.5),
            .line("42 0 m -38 0 l -20 -13 m -38 0 l -20 13 l", .warning, width: 4.5),
        ]
        let hands: [SketchMark] = [
            .card(CGRect(x: 150, y: 112, width: 24, height: 17), radius: 8.5, .solid(0x7a45ff)),
            .card(CGRect(x: 302, y: 101, width: 24, height: 17), radius: 8.5, .solid(0x7a45ff)),
        ]
        return [
            SketchLayer([ground, .oval(240, 264, 130, 7, .shade)]),
            SketchLayer(
                Vane(gaze: CGPoint(x: 0, y: 5), mouth: .flat).standing(240, 146, scale: 1.3), entrance: .rise()),
            SketchLayer(
                [
                    SketchLayer(envelope.placed(240, 190, turned: -4)),
                    SketchLayer(
                        stamp.placed(-54, 30, turned: -10, scale: 0.88).placed(240, 190, turned: -4), entrance: .stamp),
                ], answer: .init(active: SketchMotion(y: -5, turn: -1.5))),
            SketchLayer(hands),
        ]
    }

    /// A certificate is a wax seal, and this one is broken.
    static var brokenSeal: [SketchLayer] {
        let vane = Vane(
            gaze: CGPoint(x: -5, y: -4), eyes: .alarmed, mouth: .gasp, arms: "-34 -32 m -50 -34 -62 -40 -72 -46 c",
            isCurious: false)
        let letter: [SketchMark] = [
            .card(CGRect(x: -143, y: -83, width: 286, height: 166), radius: 12, .paper, edge: .paperEdge),
            .shape("-139 -78 m -10 8 l 0 15 10 8 q 139 -78 l", .paperShade, edge: .paperEdge),
            SketchMark.shape("-4 50 m 1 57 l 6 52 l h 18 50 m 22 54 l 26 49 l h", .solid(0xc81f4e))
                .placed(0, 12, scale: 1.12),
        ]
        let left = half("-60 -60 m 4 -60 l -6 -26 l 7 -8 l -5 14 l 5 34 l 0 60 l -60 60 l h").placed(-7, 3, turned: -8)
        let right = half("60 -60 m 4 -60 l -6 -26 l 7 -8 l -5 14 l 5 34 l 0 60 l 60 60 l h").placed(8, -1, turned: 9)
        func inPlace(_ marks: [SketchMark]) -> [SketchMark] {
            marks.placed(0, 12, scale: 1.12).placed(204, 178, turned: -3)
        }
        return [
            SketchLayer([ground, .oval(214, 266, 140, 7, .shade)] + letter.placed(204, 178, turned: -3)),
            SketchLayer(inPlace(left), entrance: .crack(from: SketchMotion(x: 8, y: -2, turn: 8))),
            SketchLayer(inPlace(right), entrance: .crack(from: SketchMotion(x: -9, y: 1, turn: -9))),
        ] + vane.standing(398, 266, scale: 1.02, front: magnifier.placed(302, 206))
    }

    private static func half(_ window: String) -> [SketchMark] {
        let marks: [SketchMark] = [
            .shape(
                """
                0 -41 m 10 -46 16 -36 26 -34 c 36 -32 36 -20 41 -12 c 46 -4 38 4 40 14 c 42 26 30 28 24 36 c \
                16 44 8 36 -2 41 c -12 44 -18 36 -28 33 c -38 28 -36 18 -41 8 c -45 -2 -37 -8 -38 -18 c \
                -38 -30 -26 -30 -20 -37 c -14 -44 -8 -37 0 -41 c h
                """, .blend(.wax)),
            .ring(0, 0, 28, .solid(0x7d0f31), width: 3).with(\.opacity, 0.35),
            .card(CGRect(x: -13, y: -4, width: 26, height: 19), radius: 4, .solid(0xffffff)).with(\.opacity, 0.85),
            .line(
                "-8 -4 m -8 -10 l -8 -14.4 -4.4 -18 0 -18 c 4.4 -18 8 -14.4 8 -10 c 8 -4 l", .solid(0xffffff), width: 5
            )
            .with(\.opacity, 0.85),
        ]
        let edge = Path(outline: window)
        return marks.map { $0.with(\.window, edge) }
    }

    /// A glass bell keeps the request outside.
    static var jar: [SketchLayer] {
        Vane(gaze: CGPoint(x: 3, y: -2)).standing(240, 246, scale: 1.32, behind: plinth) + [
            bell,
            SketchLayer(
                [SketchMark.oval(414, 276, 34, 5, .shade)] + letter(60, 38).placed(414, 256, turned: 14),
                entrance: .approach),
        ]
    }

    #if !PLUME_STORE
        /// A lure tied from a feather like Plume’s own, with a hook inside.
        static var lure: [SketchLayer] {
            let vane = Vane(
                gaze: CGPoint(x: 5, y: -4), eyes: .alarmed, mouth: .gasp, arms: "34 -24 m 44 -20 50 -14 52 -6 c",
                isCurious: false)
            let bait: [SketchMark] =
                [
                    .line("278 -60 m 278 84 l", .metal, width: 2), .ring(278, 91, 7, .metal, width: 5),
                ] + Feather.held(x: 280, y: 112, at: CGPoint(x: 291, y: 940), turned: 122, scale: 0.17) + [
                    .line("278 98 m 278 196 l 278 244 208 244 208 196 c 208 168 l", .metal, width: 8),
                    .shape("208 160 m 196 186 l 208 180 l 216 182 l h", .metal, edge: .metal, width: 3),
                    .line("270 106 m 286 111 l 270 114 m 286 119 l 270 122 m 286 127 l", .warning, width: 6),
                ]
            return [
                SketchLayer([
                    .oval(258, 158, 176, 122, .warning).with(\.opacity, 0.1), .oval(116, 272, 58, 7, .shade),
                ]),
                SketchLayer(bait, entrance: .swing),
                SketchLayer(
                    vane.standing(116, 270, scale: 1.12), answer: .init(active: SketchMotion(x: -34, turn: -7))),
            ]
        }
    #endif
}
