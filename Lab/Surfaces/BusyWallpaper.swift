import AppKit
import SwiftUI

/// Rich silk folds with high-contrast edges in both appearances.
struct BusyWallpaper: View {
    let isDark: Bool

    private static let meshPoints: [SIMD2<Float>] = [
        [0, 0], [0.5, 0], [1, 0],
        [0, 0.5], [0.48, 0.52], [1, 0.5],
        [0, 1], [0.5, 1], [1, 1],
    ]

    private static let darkColors: [Color] = [
        Color(red: 0.02, green: 0.08, blue: 0.11), Color(red: 0.05, green: 0.25, blue: 0.31),
        Color(red: 0.58, green: 0.32, blue: 0.24),
        Color(red: 0.04, green: 0.15, blue: 0.21), Color(red: 0.06, green: 0.32, blue: 0.38),
        Color(red: 0.08, green: 0.38, blue: 0.42),
        Color(red: 0.01, green: 0.05, blue: 0.09), Color(red: 0.60, green: 0.36, blue: 0.27),
        Color(red: 0.14, green: 0.42, blue: 0.44),
    ]

    private static let lightColors: [Color] = [
        Color(red: 0.82, green: 0.92, blue: 0.94), Color(red: 0.64, green: 0.84, blue: 0.88),
        Color(red: 0.98, green: 0.78, blue: 0.68),
        Color(red: 0.78, green: 0.90, blue: 0.92), Color(red: 0.70, green: 0.87, blue: 0.90),
        Color(red: 0.95, green: 0.83, blue: 0.75),
        Color(red: 0.92, green: 0.96, blue: 0.96), Color(red: 0.97, green: 0.80, blue: 0.72),
        Color(red: 0.68, green: 0.86, blue: 0.88),
    ]

    var body: some View {
        ZStack {
            MeshGradient(
                width: 3, height: 3, points: Self.meshPoints, colors: isDark ? Self.darkColors : Self.lightColors)
            // Crisp diagonal ribbons make behind-window blur strength differences immediately visible across options.
            Canvas { context, size in
                let ribbon = Path { path in
                    path.move(to: CGPoint(x: size.width * 0.08, y: size.height * 0.14))
                    path.addCurve(
                        to: CGPoint(x: size.width * 0.92, y: size.height * 0.82),
                        control1: CGPoint(x: size.width * 0.45, y: size.height * 0.05),
                        control2: CGPoint(x: size.width * 0.55, y: size.height * 0.92))
                }
                context.stroke(
                    ribbon,
                    with: .color(
                        isDark ? Color(red: 0.35, green: 0.78, blue: 0.80).opacity(0.45) : Color.white.opacity(0.65)),
                    lineWidth: 28)
                let accent = Path { path in
                    path.move(to: CGPoint(x: size.width * 0.15, y: size.height * 0.88))
                    path.addCurve(
                        to: CGPoint(x: size.width * 0.88, y: size.height * 0.12),
                        control1: CGPoint(x: size.width * 0.38, y: size.height * 0.55),
                        control2: CGPoint(x: size.width * 0.68, y: size.height * 0.42))
                }
                context.stroke(
                    accent,
                    with: .color(
                        isDark
                            ? Color(red: 0.92, green: 0.56, blue: 0.40).opacity(0.50)
                            : Color(red: 0.88, green: 0.62, blue: 0.48).opacity(0.55)),
                    lineWidth: 16)
            }
        }
    }
}
