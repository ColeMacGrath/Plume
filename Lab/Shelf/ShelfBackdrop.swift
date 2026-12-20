import SwiftUI

/// Synthetic wallpaper for repeatable comparisons in both appearances.
struct ShelfBackdrop: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark: [Color] = [
            Color(red: 0.02, green: 0.07, blue: 0.1), Color(red: 0.04, green: 0.2, blue: 0.25),
            Color(red: 0.45, green: 0.25, blue: 0.2),
            Color(red: 0.03, green: 0.12, blue: 0.17), Color(red: 0.05, green: 0.25, blue: 0.3),
            Color(red: 0.06, green: 0.3, blue: 0.34),
            Color(red: 0.01, green: 0.04, blue: 0.08), Color(red: 0.5, green: 0.3, blue: 0.24),
            Color(red: 0.12, green: 0.36, blue: 0.38),
        ]
        let light: [Color] = [
            Color(red: 0.86, green: 0.93, blue: 0.94), Color(red: 0.7, green: 0.86, blue: 0.88),
            Color(red: 0.97, green: 0.8, blue: 0.72),
            Color(red: 0.8, green: 0.9, blue: 0.92), Color(red: 0.74, green: 0.88, blue: 0.9),
            Color(red: 0.66, green: 0.84, blue: 0.86),
            Color(red: 0.92, green: 0.95, blue: 0.95), Color(red: 0.96, green: 0.83, blue: 0.76),
            Color(red: 0.72, green: 0.87, blue: 0.88),
        ]
        MeshGradient(
            width: 3, height: 3,
            points: [[0, 0], [0.5, 0], [1, 0], [0, 0.5], [0.45, 0.55], [1, 0.5], [0, 1], [0.5, 1], [1, 1]],
            colors: scheme == .dark ? dark : light)
    }
}
