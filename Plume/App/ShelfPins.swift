import Foundation

/// Joins the tabs of a window with the shelf of its start page.
extension TabsModel {
    /// The pinned sites in their saved order, as the shelf shows them.
    var shelfPins: [ShelfPin] {
        session.tabs.prefix(while: \.pinned).compactMap { tab in
            guard let site = tab.savedAddress?.authority ?? tab.address?.authority else { return nil }
            return ShelfPin(
                id: tab.id, title: tab.pinCaption ?? decoration(for: tab.id).title, site: site,
                image: pinImage(for: tab), open: tab.state != .closed, editable: canEdit(tab))
        }
    }
}
