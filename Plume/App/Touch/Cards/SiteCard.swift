import SwiftUI

/// What the site on screen may do, with the same controls as on the Mac.
struct SiteCard: View {
    /// The window.
    let stage: Stage

    var body: some View {
        let browser = stage.browser, tab = browser.tab
        if let page = tab.page, let rules = page.scripts, let site = page.siteDetailsSite {
            ScriptControls(
                page: page, rules: rules, site: site, privateWindow: browser.space.isPrivate,
                permissions: browser.space.isPrivate ? nil : browser.sessions.permissions
            )
            .scrollDisabled(true)
            .spaceTint(browser.space.color)
            .onAppear { page.showingScripts = true }
            .onDisappear { page.showingScripts = false }
            // Its own Done button ends the card.
            .onChange(of: page.showingScripts) { _, isShown in if !isShown { stage.closeCard() } }
        } else if let file = tab.file {
            FileCard(file: file, stage: stage)
        } else {
            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    TouchIcon(tab: tab, side: 34)
                    Text(verbatim: tab.host).font(.headline).lineLimit(2)
                    Spacer(minLength: 0)
                }
                Text("Site controls appear when the page has loaded.").font(.subheadline).muted()
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(20)
        }
    }
}

#if DEBUG
    #Preview {
        TouchPreview { SiteCard(stage: $0) }
    }
#endif
