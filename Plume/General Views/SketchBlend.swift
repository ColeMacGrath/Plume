import SwiftUI

/// The gradients shared by the drawings and the app icon.
nonisolated enum SketchBlend {
    /// The blue strand of the app icon.
    case ocean
    /// The violet strand of the app icon.
    case violet
    /// The orange strand of the app icon.
    case ember
    /// Vane’s body.
    case plumage
    /// Vane’s tip.
    case tip
    /// Sealing wax.
    case wax
    /// The teal of Plume’s own objects.
    case teal
    /// Reflections across a glass jar.
    case glass

    private var stops: [Gradient.Stop] {
        switch self {
        case .ocean: Self.pair(0x6a48ff, 0x22a6ff)
        case .violet: Self.pair(0xff55b8, 0x8b3dff, opacity: 0.72)
        case .ember: Self.pair(0xffa02a, 0xff2f78, opacity: 0.9)
        case .plumage:
            [
                .init(color: Color(rgb: 0xff62bd), location: 0), .init(color: Color(rgb: 0x8a48ff), location: 0.42),
                .init(color: Color(rgb: 0x2a8dff), location: 1),
            ]
        case .tip: Self.pair(0xffa73a, 0xff3d78)
        case .wax: Self.pair(0xff7a5c, 0xc81f4e)
        case .teal: Self.pair(0x1a8f94, 0x056169)
        case .glass:
            [
                .init(color: .white.opacity(0.42), location: 0), .init(color: .white.opacity(0.06), location: 0.3),
                .init(color: .white.opacity(0.04), location: 0.8), .init(color: .white.opacity(0.3), location: 1),
            ]
        }
    }

    private var direction: (start: UnitPoint, end: UnitPoint) {
        switch self {
        case .ocean, .violet, .ember, .tip: (.top, .bottom)
        case .plumage: (UnitPoint(x: 0.8, y: 0), UnitPoint(x: 0.2, y: 1))
        case .wax: (.topLeading, UnitPoint(x: 0.3, y: 1))
        case .teal: (.topLeading, .bottomTrailing)
        case .glass: (.leading, .trailing)
        }
    }

    /// Stretches the gradient over one shape.
    ///
    /// - Parameter rect: The bounds of the shape.
    /// - Returns: The shading for a graphics context.
    func shading(in rect: CGRect) -> GraphicsContext.Shading {
        let (start, end) = direction
        return .linearGradient(
            Gradient(stops: stops),
            startPoint: CGPoint(x: rect.minX + start.x * rect.width, y: rect.minY + start.y * rect.height),
            endPoint: CGPoint(x: rect.minX + end.x * rect.width, y: rect.minY + end.y * rect.height))
    }

    private static func pair(_ first: UInt32, _ last: UInt32, opacity: Double = 1) -> [Gradient.Stop] {
        [
            .init(color: Color(rgb: first).opacity(opacity), location: 0),
            .init(color: Color(rgb: last).opacity(opacity), location: 1),
        ]
    }
}
