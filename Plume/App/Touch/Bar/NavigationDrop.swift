import SwiftUI

/// Back or Forward.
///
/// It comes out of the main button when there is a page to go to.
struct NavigationDrop: View {
    /// The window.
    let stage: Stage
    /// The button.
    let control: BarControl
    /// Its picture, by its system name.
    let symbol: String
    /// Its name.
    let title: LocalizedStringKey
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let isVisible = stage.isVisible(control)
        GlassDrop(
            frame: stage.frame(control), tint: stage.tint(control, in: scheme).opacity(isVisible ? 1 : 0),
            hasGlass: isVisible || !stage.isGridShown, part: control == .back ? .back : .forward
        ) {
            Image(systemName: symbol)
                .font(.title3.weight(.medium))
                .opacity(isVisible ? 1 : 0)
                .barTouch(control, stage: stage)
        }
        .allowsHitTesting(isVisible)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { stage.tap(control) }
        .accessibilityHidden(!isVisible)
    }
}
