import AppKit
import SwiftUI

/// Very dark midnight wallpaper with sharp luminous streaks to stress-test edge bleed and contrast.
struct DarkWallpaper: View {
    private static let meshPoints: [SIMD2<Float>] = [
        [0, 0], [0.5, 0], [1, 0],
        [0, 0.5], [0.5, 0.5], [1, 0.5],
        [0, 1], [0.5, 1], [1, 1],
    ]

    private static let colors: [Color] = [
        Color(red: 0.01, green: 0.02, blue: 0.04), Color(red: 0.02, green: 0.04, blue: 0.08),
        Color(red: 0.05, green: 0.03, blue: 0.06),
        Color(red: 0.02, green: 0.05, blue: 0.08), Color(red: 0.03, green: 0.07, blue: 0.11),
        Color(red: 0.06, green: 0.04, blue: 0.05),
        Color(red: 0.01, green: 0.01, blue: 0.02), Color(red: 0.03, green: 0.03, blue: 0.05),
        Color(red: 0.02, green: 0.05, blue: 0.07),
    ]

    var body: some View {
        ZStack {
            MeshGradient(width: 3, height: 3, points: Self.meshPoints, colors: Self.colors)
            Canvas { context, size in
                let streak1 = Path { path in
                    path.move(to: CGPoint(x: 0, y: size.height * 0.28))
                    path.addLine(to: CGPoint(x: size.width, y: size.height * 0.58))
                }
                context.stroke(
                    streak1, with: .color(Color(red: 0.15, green: 0.85, blue: 0.95).opacity(0.60)), lineWidth: 6)
                let streak2 = Path { path in
                    path.move(to: CGPoint(x: 0, y: size.height * 0.72))
                    path.addLine(to: CGPoint(x: size.width, y: size.height * 0.36))
                }
                context.stroke(
                    streak2, with: .color(Color(red: 1.00, green: 0.58, blue: 0.22).opacity(0.55)), lineWidth: 5)
            }
        }
    }
}
