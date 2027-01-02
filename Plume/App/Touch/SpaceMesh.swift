import SwiftUI

/// The background of a start page on iPhone and iPad: soft light in the color of the space.
///
/// An app there can’t see the wallpaper, so this takes its place. It is drawn once and never moves.
struct SpaceMesh: View {
    /// The color of the space.
    let color: Color
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        if theme.increased {
            theme.surface
        } else {
            MeshGradient(width: 3, height: 3, points: Self.points, colors: theme.dark ? dark : light)
        }
    }

    /// The middle leans to one side, so the light doesn’t look like a grid.
    private static let points: [SIMD2<Float>] = [
        [0, 0], [0.42, 0], [1, 0],
        [0, 0.55], [0.62, 0.42], [1, 0.48],
        [0, 1], [0.55, 1], [1, 1],
    ]

    private var dark: [Color] {
        let cool = color.mix(with: .blue, by: 0.35), warm = color.mix(with: .purple, by: 0.35)
        return [
            cool.mix(with: .black, by: 0.05), color.mix(with: .black, by: 0.30), warm.mix(with: .black, by: 0.10),
            color.mix(with: .black, by: 0.45), color.mix(with: .black, by: 0.15), cool.mix(with: .black, by: 0.45),
            color.mix(with: .black, by: 0.75), warm.mix(with: .black, by: 0.60), color.mix(with: .black, by: 0.40),
        ]
    }

    private var light: [Color] {
        let cool = color.mix(with: .blue, by: 0.35), warm = color.mix(with: .purple, by: 0.35)
        return [
            cool.mix(with: .white, by: 0.55), color.mix(with: .white, by: 0.75), warm.mix(with: .white, by: 0.60),
            color.mix(with: .white, by: 0.80), color.mix(with: .white, by: 0.92), cool.mix(with: .white, by: 0.78),
            cool.mix(with: .white, by: 0.62), warm.mix(with: .white, by: 0.85), color.mix(with: .white, by: 0.65),
        ]
    }
}

#if DEBUG
    #Preview { SpaceMesh(color: .teal).ignoresSafeArea() }
#endif
