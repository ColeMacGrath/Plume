import SwiftUI

/// The picture of a page on its card.
struct CardPicture: View {
    /// The tab.
    let tab: TouchTab
    /// The space.
    let space: TouchSpace

    var body: some View {
        if space.isPrivate {
            PrivateCover(space: space)
        } else if tab.isBlank {
            ZStack {
                Rectangle().fill(.background)
                space.color.opacity(0.2)
                SpaceMark(space: space).imageScale(.large).spaceInk(space.color)
            }
        } else if tab.failed {
            ZStack {
                Rectangle().fill(.background)
                Image(systemName: "wifi.slash").font(.largeTitle).muted()
            }
        } else if let record = tab.record {
            TabPicture(tabs: tab.model, tab: record) { image in
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    ZStack {
                        Rectangle().fill(.background)
                        space.color.opacity(0.12)
                        TouchIcon(tab: tab, side: 44)
                    }
                }
            }
        }
    }
}

#if DEBUG
    #Preview {
        TouchPreview { CardPicture(tab: $0.browser.tab, space: $0.browser.space).frame(width: 180, height: 260) }
    }
#endif
