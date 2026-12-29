import SwiftUI

/// Copies the address of the page, visits a copied one, or closes the tab.
struct AddressMenu: View {
    /// The window.
    let stage: Stage

    var body: some View {
        let tab = stage.browser.tab
        if tab.record?.address != nil {
            Button("Copy address", systemImage: "document.on.document") { stage.copyAddress(of: tab) }
                .onAppear { stage.checkClipboard() }
        }
        if stage.hasCopiedSite {
            Button("Visit copied site", systemImage: "arrow.right.page.on.clipboard") { stage.visitCopiedSite() }
        }
        if !tab.isBlank {
            Button("Close tab", systemImage: "xmark", role: .destructive) {
                stage.closeTab(tab, from: CGPoint(x: stage.pageArea.minX, y: 120))
            }
        }
    }
}

#if DEBUG
    #Preview {
        TouchPreview { stage in
            Menu(stage.browser.tab.title) { AddressMenu(stage: stage) }
        }
    }
#endif
