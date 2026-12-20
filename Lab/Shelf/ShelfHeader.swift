import SwiftUI

/// The space title, date, and search bar above the shelf on the start page.
struct ShelfHeader: View {
    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { colorScheme == .dark }
    private var ink: Color { isDark ? .white : Color(red: 13 / 255, green: 34 / 255, blue: 41 / 255) }
    private var pillFill: Color { ink.opacity(isDark ? 0.11 : 0.07) }
    private var pillEdge: Color { Color.white.opacity(isDark ? 0.28 : 0.85) }

    var body: some View {
        VStack(spacing: 0) {
            Text(verbatim: "Personal").font(.system(size: 62, weight: .bold)).tracking(-2.5).frame(height: 62)
            Text(verbatim: "Wednesday, 16 December").font(.system(size: 16, weight: .medium)).frame(height: 19)
                .padding(.top, 12)
            HStack(spacing: 14) {
                Image(systemName: "magnifyingglass")
                Text(verbatim: "Search or enter address")
                Spacer()
                Text(verbatim: "⌘T").font(.system(size: 14))
            }
            .font(.system(size: 17))
            .padding(.horizontal, 22)
            .frame(height: 56)
            .background(pillFill, in: .capsule)
            .overlay { Capsule().strokeBorder(pillEdge, lineWidth: 1) }
            .padding(.top, 30)
        }
        .foregroundStyle(ink)
    }
}
