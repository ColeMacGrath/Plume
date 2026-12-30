import SwiftUI

/// A tiny window in that style.
struct LayoutPicture: View {
    /// The style it shows.
    let style: LayoutStyle
    /// The color of the space.
    let color: Color

    var body: some View {
        RoundedRectangle(cornerRadius: 9)
            .fill(.background)
            .overlay {
                switch style {
                case .touch:
                    HStack(spacing: 5) {
                        Circle().frame(width: 10)
                        Capsule().frame(width: 40)
                        Circle().frame(width: 10)
                    }
                    .frame(height: 10)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(7)
                case .mac:
                    VStack(spacing: 5) {
                        ForEach(0..<4, id: \.self) { _ in RoundedRectangle(cornerRadius: 2).frame(height: 6) }
                        Spacer(minLength: 0)
                    }
                    .padding(6)
                    .frame(width: 38)
                    .background(color.opacity(0.2))
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .spaceInk(color)
            .clipShape(.rect(cornerRadius: 9))
            .frame(height: 78)
            .accessibilityHidden(true)
    }
}

#if DEBUG
    #Preview {
        HStack {
            LayoutPicture(style: .touch, color: .teal)
            LayoutPicture(style: .mac, color: .teal)
        }
        .padding()
    }
#endif
