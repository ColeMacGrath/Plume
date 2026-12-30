import SwiftUI

/// The start page of Plume for Mac: the space, the day, search, and the shelf.
struct MacStartPage: View {
    /// The window.
    let stage: Stage
    /// The tab, if one is open.
    let tab: TouchTab?

    var body: some View {
        let space = stage.browser.space
        VStack(spacing: 0) {
            Text(space.name).font(Theme.name).tracking(Theme.nameTracking).lineLimit(1).minimumScaleFactor(0.6)
            StartDate().font(Theme.date)
                .muted()
            Button {
                stage.open(.search)
            } label: {
                Label("Search or enter address", systemImage: "magnifyingglass")
                    .muted()
                    .padding(.horizontal, 24)
                    .frame(maxWidth: .infinity, minHeight: Theme.search, alignment: .leading)
                    .background(.background, in: .capsule)
                    .overlay { Capsule().strokeBorder(.separator) }
                    .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .padding(.top, Theme.searchGap)
            .frame(maxWidth: Theme.column)
            // Room for the site that pops out.
            TouchShelfView(stage: stage, tab: tab, metrics: .mac, most: 3).padding(.top, 88)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            SpaceBackdrop(color: space.color, top: 0.32, bottom: 0.06)
        }
    }
}

#if DEBUG
    #Preview {
        TouchPreview(sites: [], pins: 12) { MacStartPage(stage: $0, tab: $0.browser.tab) }
    }
#endif
