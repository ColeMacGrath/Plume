#if os(macOS)
    import SwiftUI

    /// Scenes for the end of a sign-in that belongs to an app on this Mac.
    nonisolated extension VaneScene {
        /// The letter reaches the app and Vane waves it off.
        static var delivery: [SketchLayer] {
            let vane = Vane(
                gaze: CGPoint(x: 5, y: -4),
                arms: "36 -32 m 56 -46 62 -64 60 -84 c -34 -24 m -46 -20 -52 -14 -54 -6 c")
            let app: [SketchMark] = [
                .card(CGRect(x: -62, y: -62, width: 124, height: 124), radius: 29.8, .blend(.teal)),
                .line("-26 2 m -8 20 l 28 -20 l", .solid(0xffffff), width: 13),
            ]
            let scenery: [SketchMark] =
                [
                    ground, .oval(118, 270, 54, 7, .shade), .oval(370, 270, 56, 7, .shade),
                    SketchMark.line("150 178 m 200 96 236 214 282 128 c", .pencil, width: 3.5).with(\.dash, [1, 11]),
                ] + app.placed(370, 196)
            return [
                SketchLayer(scenery), SketchLayer(letter(92, 58).placed(318, 112, turned: -14), entrance: .fly),
            ] + vane.standing(116, 268, scale: 1.15)
        }

        /// The answer was no, so Vane sits on the letter.
        static var keptLetter: [SketchLayer] {
            [
                SketchLayer(
                    [ground, .oval(240, 276, 130, 7, .shade)] + letter(228, 92, isSealed: false).placed(240, 228)),
                SketchLayer(Vane(eyes: .closed).standing(240, 214, scale: 1.3), entrance: .plop()),
            ]
        }

        /// Vane knocks on the app’s door with the letter in hand, and nobody opens.
        static var closedDoor: [SketchLayer] {
            let vane = Vane(
                gaze: CGPoint(x: 5, y: -3), mouth: .flat,
                arms: "36 -34 m 50 -46 60 -60 66 -74 c -36 -26 m -48 -30 -54 -34 -58 -42 c")
            let door: [SketchMark] = [
                missingApp(168, dash: [9, 8]), .oval(-54, 10, 7, .pencil),
            ]
            return [
                SketchLayer([ground, .oval(180, 272, 52, 7, .shade)] + door.placed(334, 178)),
                SketchLayer(
                    [.line("238 146 m 226 136 l 250 130 m 244 115 l 266 122 m 267 107 l", .accent, width: 5)],
                    entrance: .appear),
            ] + vane.standing(172, 270, scale: 1.2, front: letter(76, 48).placed(102, 196, turned: -16))
        }

        /// The same bell as the kill switch, because the same rules stopped the letter.
        static var keptInside: [SketchLayer] {
            let vane = Vane(
                gaze: CGPoint(x: 5, y: -1), mouth: .sad, arms: "36 -30 m 46 -28 50 -24 54 -18 c")
            return vane.standing(
                240, 248, scale: 1.1, behind: plinth + [missingApp(70, dash: [9, 8]).placed(418, 212)],
                front: letter(50, 32).placed(302, 216, turned: 10)) + [bell]
        }

        private static func missingApp(_ side: CGFloat, dash: [CGFloat]) -> SketchMark {
            .card(
                CGRect(x: -side / 2, y: -side / 2, width: side, height: side), radius: side * 0.24, .paperShade,
                edge: .pencil, width: 3
            ).with(\.dash, dash)
        }
    }
#endif
