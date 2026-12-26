import SwiftUI

/// The picture of a tab’s site, the same one as in the sidebar on the Mac.
struct TouchIcon: View {
    /// The tab.
    let tab: TouchTab
    /// The side, in points.
    let side: CGFloat

    var body: some View {
        let record = tab.record
        TabIcon(
            badge: tab.badge, site: record?.address?.authority, pinTitle: record?.pinTitle, artwork: record?.artwork,
            side: side)
    }
}
