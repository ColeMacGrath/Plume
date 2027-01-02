import SwiftUI

/// The mark of a space on its button: its chosen icon, first letter or the masks of private browsing.
struct SpaceMark: View {
    /// The space.
    let space: TouchSpace

    var body: some View {
        if space.isPrivate {
            Image(systemName: "theatermasks.fill").font(.title3.weight(.medium))
        } else {
            SpaceBadge(icon: space.icon, initial: space.letter).font(.title3.weight(.semibold)).fontDesign(.rounded)
                .contentTransition(
                    .opacity)
        }
    }
}

#if DEBUG
    #Preview {
        TouchPreview { SpaceMark(space: $0.browser.space) }
    }
#endif
