import SwiftUI

/// Stand-in article pane for full-window sidebar comparison.
struct ArticleSamplePane: View {
    /// Whether dark mode is active.
    let isDark: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                Color(red: 42 / 255, green: 59 / 255, blue: 66 / 255)
                Ellipse()
                    .fill(Color(red: 31 / 255, green: 127 / 255, blue: 134 / 255))
                    .frame(width: 660, height: 170)
                Ellipse()
                    .fill(Color(red: 55 / 255, green: 163 / 255, blue: 164 / 255))
                    .frame(width: 440, height: 100)
                Image(systemName: "star.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(Color(red: 234 / 255, green: 122 / 255, blue: 82 / 255))
                    .offset(x: 150, y: -10)
            }
            .frame(height: 252)
            .clipped()

            VStack(alignment: .leading, spacing: 16) {
                Text(verbatim: "Winter in the tide pools")
                    .font(.system(size: 44, weight: .bold))
                    .tracking(-1.1)
                Text(verbatim: "When the storms arrive, the smallest animals on the shore hold on and wait.")
                    .font(.system(size: 20))
                    .foregroundStyle(
                        isDark ? Color(red: 0.66, green: 0.74, blue: 0.75) : Color(red: 0.29, green: 0.38, blue: 0.40))
                Text(
                    verbatim:
                        "Cold water carries more oxygen, so a winter pool can be busier than a summer one. Anemones fold in at low tide and open again as soon as the first wave reaches them."
                )
                .font(.system(size: 17))
                .lineSpacing(7)
                Text(
                    verbatim:
                        "Look under the ledges first. Sea stars gather where the surge is weakest, often two or three to a crack, and stay there until the swell drops."
                )
                .font(.system(size: 17))
                .lineSpacing(7)
                Text(verbatim: "Go an hour before low water")
                    .font(.system(size: 22, weight: .bold))
                    .padding(.top, 8)
                Text(
                    verbatim:
                        "You want the sea still leaving while you explore. Walk the outer rocks first, work your way back toward the beach, and keep the waves in view the whole time."
                )
                .font(.system(size: 17))
                .lineSpacing(7)
            }
            .foregroundStyle(
                isDark ? Color(red: 0.92, green: 0.95, blue: 0.95) : Color(red: 0.07, green: 0.15, blue: 0.17)
            )
            .padding(.horizontal, 56)
            .padding(.vertical, 40)
            .frame(maxWidth: 780, alignment: .leading)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(isDark ? Color(red: 15 / 255, green: 26 / 255, blue: 29 / 255) : .white)
        }
    }
}
