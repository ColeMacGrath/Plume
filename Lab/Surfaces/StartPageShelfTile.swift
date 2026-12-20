import SwiftUI

/// One icon on the shelf, with the design's light upper edge and shadow.
struct StartPageShelfTile: View {
    let icon: SurfaceShelfIcon
    let side: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: side * 0.28)
        Image(systemName: icon.symbol)
            .font(.system(size: side * 0.42, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: side, height: side)
            .background {
                shape.fill(icon.color.shadow(.inner(color: .white.opacity(0.35), radius: 0, y: 1)))
                    .shadow(color: .black.opacity(0.24), radius: 10, y: 8)
            }
    }
}
