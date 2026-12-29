import SwiftUI

/// The space's name above its tabs.
///
/// It opens the list of spaces.
struct SpaceMenu: View {
    /// The window.
    let stage: Stage

    var body: some View {
        Menu {
            ForEach(stage.browser.spaces) { space in
                Button(space.name, systemImage: space.isPrivate ? "theatermasks" : "circle.fill") {
                    stage.show(space, from: CGPoint(x: stage.pageArea.minX, y: 170))
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(stage.browser.space.name)
                Image(systemName: "chevron.down").imageScale(.small)
                Spacer(minLength: 0)
            }
            .font(.footnote.weight(.semibold))
            .muted()
            .padding(.horizontal, 6)
            .frame(minHeight: 40)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Spaces")
        .accessibilityValue(stage.browser.space.name)
    }
}

#if DEBUG
    #Preview {
        TouchPreview { SpaceMenu(stage: $0).frame(width: 260) }
    }
#endif
