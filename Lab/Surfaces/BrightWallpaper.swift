import AppKit
import SwiftUI

/// Very bright high-key wallpaper to stress-test dark and light text contrast.
struct BrightWallpaper: View {
    private static let meshPoints: [SIMD2<Float>] = [
        [0, 0], [0.5, 0], [1, 0],
        [0, 0.5], [0.5, 0.5], [1, 0.5],
        [0, 1], [0.5, 1], [1, 1],
    ]

    private static let colors: [Color] = [
        Color(red: 0.98, green: 0.99, blue: 1.00), Color(red: 0.94, green: 0.97, blue: 0.99),
        Color(red: 1.00, green: 0.97, blue: 0.90),
        Color(red: 0.95, green: 0.98, blue: 0.99), Color(red: 1.00, green: 1.00, blue: 0.98),
        Color(red: 0.99, green: 0.95, blue: 0.88),
        Color(red: 0.93, green: 0.96, blue: 0.98), Color(red: 0.98, green: 0.96, blue: 0.93),
        Color(red: 0.96, green: 0.98, blue: 0.99),
    ]

    var body: some View {
        ZStack {
            MeshGradient(width: 3, height: 3, points: Self.meshPoints, colors: Self.colors)
            Canvas { context, size in
                for step in stride(from: 0.0, to: size.width, by: 56) {
                    let rect = CGRect(x: step, y: 0, width: 10, height: size.height)
                    context.fill(Path(rect), with: .color(Color(red: 0.82, green: 0.88, blue: 0.92).opacity(0.35)))
                }
            }
        }
    }
}
