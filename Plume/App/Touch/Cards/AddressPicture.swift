import SwiftUI

/// A tiny open iPhone Duo with the address on one side.
struct AddressPicture: View {
    /// Whether it is on the left.
    let isLeft: Bool
    /// The side of the buttons.
    let rail: HorizontalEdge
    /// The color of the space.
    let color: Color

    var body: some View {
        HStack(alignment: .bottom, spacing: 5) {
            if rail == .leading { buttons }
            Capsule().frame(width: 40, height: 10).frame(maxWidth: .infinity, alignment: isLeft ? .leading : .trailing)
            if rail == .trailing { buttons }
        }
        .padding(7)
        .frame(maxWidth: .infinity, alignment: .bottom)
        .frame(height: 78, alignment: .bottom)
        .spaceInk(color)
        .background(.background, in: .rect(cornerRadius: 9))
        .accessibilityHidden(true)
    }

    private var buttons: some View {
        VStack(spacing: 4) {
            Circle().frame(width: 10, height: 10)
            Circle().frame(width: 10, height: 10)
        }
    }
}

#if DEBUG
    #Preview {
        AddressPicture(isLeft: true, rail: .trailing, color: .teal).padding()
    }
#endif
