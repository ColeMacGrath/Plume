import SwiftUI

/// The drawing of a page that Plume shows in place of a website or a list.
///
/// A scene is plain data in a space of 480 by 300 points. Add a case, describe its layers and pass it to
/// ``ScenePage`` or ``SceneMessage``. ``SceneDrawing`` does the rest.
nonisolated enum VaneScene: String, CaseIterable {
    /// Three strangers read a postcard.
    case http
    /// A paper boat without wind.
    case offline
    /// A returned letter.
    case unreachable
    /// A broken wax seal.
    case certificate
    #if !PLUME_STORE
        /// A lure with a hook inside.
        case threat
    #endif
    /// A bell jar that keeps a request outside.
    case proxy
    /// A 404 with Vane as the zero.
    case notFound
    /// Vane without its tip.
    case terminated
    /// Spilled ink.
    case unavailable
    /// Vane in front of the lens.
    case capture
    #if os(macOS)
        /// A letter that reaches an app.
        case sent
        /// Vane sitting on a letter.
        case declined
        /// An app that doesn’t open its door.
        case unanswered
        /// The bell jar with the letter inside.
        case blocked
        /// A missing piece.
        case extensions
        #if !PLUME_STORE
            /// Vane waits on an address field.
            case waiting
            /// Vane sleeps on an address field.
            case paused
        #endif
    #else
        /// Vane asleep behind a mask.
        case lock
        /// A search without a result.
        case search
    #endif
    /// A torn file.
    case file
    /// A gap between books.
    case library
    /// An empty tray.
    case downloads

    /// The space that every scene is drawn in.
    static let space = CGRect(x: 0, y: 0, width: 480, height: 300)

    /// The parts of the scene, back to front.
    var layers: [SketchLayer] {
        switch self {
        case .http: Self.postcard
        case .offline: Self.boat
        case .unreachable: Self.returnedLetter
        case .certificate: Self.brokenSeal
        #if !PLUME_STORE
            case .threat: Self.lure
        #endif
        case .proxy: Self.jar
        case .notFound: Self.zero
        case .terminated: Self.undone
        case .unavailable: Self.blot
        case .capture: Self.lens
        #if os(macOS)
            case .sent: Self.delivery
            case .declined: Self.keptLetter
            case .unanswered: Self.closedDoor
            case .blocked: Self.keptInside
            case .extensions: Self.missingPiece
            #if !PLUME_STORE
                case .waiting: Self.seat(isAsleep: false)
                case .paused: Self.seat(isAsleep: true)
            #endif
        #else
            case .lock: Self.sleep
            case .search: Self.lookout
        #endif
        case .file: Self.tornFile
        case .library: Self.shelf
        case .downloads: Self.tray
        }
    }
}

nonisolated extension VaneScene {
    /// The pale ground under most scenes.
    static var ground: SketchMark {
        .shape(
            """
            36 252 m 60 214 160 226 236 218 c 320 208 372 200 430 226 c 474 256 410 284 306 278 c \
            214 286 128 292 78 280 c 38 274 24 266 36 252 c h
            """, .wash)
    }

    /// A letter with a wax seal, centered on zero.
    ///
    /// - Parameters:
    ///   - width: The width.
    ///   - height: The height.
    ///   - isSealed: Whether the wax seal is on it.
    /// - Returns: The marks from back to front.
    static func letter(_ width: CGFloat, _ height: CGFloat, isSealed: Bool = true) -> [SketchMark] {
        let x = width / 2, y = height / 2, fold = height / 10
        let flap = Path { path in
            path.move(to: CGPoint(x: -x + 4, y: -y + 5))
            path.addLine(to: CGPoint(x: -8, y: fold))
            path.addQuadCurve(to: CGPoint(x: 8, y: fold), control: CGPoint(x: 0, y: fold * 1.6))
            path.addLine(to: CGPoint(x: x - 4, y: -y + 5))
        }
        return [
            .card(CGRect(x: -x, y: -y, width: width, height: height), radius: 12, .paper, edge: .paperEdge),
            SketchMark(path: flap, fill: .paperShade, stroke: .paperEdge, width: 1.5),
        ] + (isSealed ? [.oval(0, fold, height * 0.14, .blend(.wax))] : [])
    }

    /// A postage stamp with the app icon’s feather, centered on zero.
    static var postage: [SketchMark] {
        [
            .card(
                CGRect(x: -21, y: -26, width: 42, height: 52), radius: 2, .paperShade, edge: .paperEdge, width: 3
            ).with(\.dash, [0.1, 6])
        ] + Feather.held(x: 0, y: 0, scale: 0.045)
    }

    /// The teal base with a switch under the bell jar.
    static var plinth: [SketchMark] {
        [
            ground, .oval(240, 272, 134, 9, .shade),
            .card(CGRect(x: 126, y: 248, width: 228, height: 24), radius: 12, .blend(.teal)),
            .card(CGRect(x: 222, y: 254, width: 26, height: 12), radius: 6, .solid(0xffffff)).with(\.opacity, 0.9),
            .oval(242, 260, 4.6, .solid(0x056169)),
        ]
    }

    /// The glass that comes down over Vane.
    static var bell: SketchLayer {
        let outline = "146 248 m 146 128 l 146 66 188 36 240 36 c 292 36 334 66 334 128 c 334 248 l h"
        return SketchLayer(
            [
                .shape(outline, .wash), .shape(outline, .blend(.glass)),
                .line(outline, .accent, width: 2.5).with(\.opacity, 0.55),
                .oval(240, 27, 9, .blend(.teal)),
                .line("164 214 m 164 130 l 164 102 174 82 190 70 c", .solid(0xffffff), width: 7)
                    .with(\.opacity, 0.75),
            ], entrance: .lower)
    }

    /// A magnifying glass with its handle toward the lower right, with zero beside the lens.
    static var magnifier: [SketchMark] {
        [
            .line("10 10 m 27 18 l", .metal, width: 9),
            .oval(-24, -14, 35, .solid(0xffffff)).with(\.opacity, 0.14),
            .ring(-24, -14, 35, .metal, width: 6),
            .line("-46 -26 m -42 -32.4 -35.5 -36.8 -28 -38 c", .solid(0xffffff), width: 4).with(\.opacity, 0.8),
        ]
    }

    /// Lines of text that nobody can read.
    ///
    /// - Parameters:
    ///   - outline: The lines.
    ///   - paint: The color.
    ///   - width: The thickness.
    /// - Returns: The mark.
    static func text(_ outline: String, _ paint: SketchPaint = .paperEdge, width: CGFloat = 5) -> SketchMark {
        .line(outline, paint, width: width)
    }
}
