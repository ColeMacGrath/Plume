import SwiftUI

/// Keeps one temporary image only while a visible card still represents the same document.
struct TabPicture<Content: View>: View {
    /// The window owning this presentation.
    let tabs: TabsModel
    /// The visible row or card.
    let tab: Tab
    /// Requires the row to remain an eligible background hover during capture.
    var sidebar = false
    /// Supplies the local tile when no safe image exists.
    @ViewBuilder let content: (PlatformImage?) -> Content
    @State private var result: (document: UUID, address: WebAddress?, image: PlatformImage)?

    private struct Request: Equatable {
        let document: UUID
        let address: WebAddress?
    }

    var body: some View {
        let request = tabs.pictureToken(tab).map { Request(document: $0, address: tab.address) }
        let matches = request != nil && result?.document == request?.document && result?.address == tab.address
        ZStack {
            content(matches ? result?.image : tabs.sleepingPicture(tab))
        }
        .privacySensitive()
        .task(id: request) {
            result = nil
            guard let request, let image = await tabs.picture(tab, token: request.document, sidebar: sidebar),
                !Task.isCancelled
            else { return }
            result = (request.document, request.address, image)
        }
        .onDisappear { result = nil }
    }
}
