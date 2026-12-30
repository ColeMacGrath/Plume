import SwiftUI

/// Chooses the style on iPad, or the side of the address on iPhone Duo.
struct LayoutCard: View {
    /// The window.
    let stage: Stage
    @Environment(\.dynamicTypeSize) private var size

    /// Side by side, the largest text would leave no room for the names of the choices.
    private var choices: AnyLayout {
        size.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let rail = stage.window.rail {
                Text("Address when open").font(.headline)
                choices {
                    side(.left, title: "Left", rail: rail)
                    side(.right, title: "Right", rail: rail)
                }
                Text("Closed, it fills the whole line.").font(.footnote).muted()
            } else {
                Text("Layout").font(.headline)
                choices {
                    style(.touch, title: "Touch")
                    style(.mac, title: "Mac")
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func style(_ style: LayoutStyle, title: LocalizedStringKey) -> some View {
        LayoutChoice(title: title, isChosen: stage.settings.layoutStyle == style, color: stage.browser.space.color) {
            stage.use(style)
        } picture: {
            LayoutPicture(style: style, color: stage.browser.space.color)
        }
    }

    private func side(_ side: AddressSide, title: LocalizedStringKey, rail: HorizontalEdge) -> some View {
        LayoutChoice(
            title: title, isChosen: (stage.settings.addressSide?.edge ?? rail) == side.edge,
            color: stage.browser.space.color
        ) {
            stage.use(side)
        } picture: {
            AddressPicture(isLeft: side == .left, rail: rail, color: stage.browser.space.color)
        }
    }
}

#if DEBUG
    #Preview {
        TouchPreview { LayoutCard(stage: $0) }
    }
#endif
