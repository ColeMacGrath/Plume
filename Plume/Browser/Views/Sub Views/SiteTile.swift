import SwiftUI

/// The address in the rail: the site’s picture with the state of its connection.
///
/// A click opens the full panel, where the whole host is readable.
struct SiteTile: View {
    /// The visible page, or nil for the start page and local content.
    let page: PageNavigation?
    /// The symbol without a website.
    let symbol: String
    /// Whether this site has a saved device choice in the current space.
    let remembered: Bool
    /// Opens the address.
    let open: () -> Void
    /// Opens the site’s permissions.
    let details: () -> Void
    @Environment(\.plumeTheme) private var theme

    private var site: (authority: String, secure: Bool)? {
        guard let page, page.failure == nil, case .web(let address, let secure) = page.location else { return nil }
        return (address.authority, secure)
    }

    /// The most sensitive thing in use.
    ///
    /// The panel lists all of them.
    private var permission: (symbol: String, name: LocalizedStringResource)? {
        guard let page, page.permissionIcons(remembered: remembered) > 0 else { return nil }
        if page.camera { return ("video.fill", "Camera on") }
        if page.microphone { return ("mic.fill", "Microphone on") }
        if page.locationSite != nil { return ("location.fill", "Location allowed") }
        return ("hand.raised.fill", "Site permissions")
    }

    var body: some View {
        let site = site
        Button(action: open) {
            VStack(spacing: Theme.hair) {
                if let page, let site {
                    TabIcon(badge: page.decoration, site: site.authority, side: Theme.icon)
                    Image(systemName: site.secure ? "lock.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: site.secure ? Theme.gap : Theme.inset, weight: .semibold))
                        .foregroundStyle(site.secure ? theme.muted : theme.hangUp)
                } else {
                    Image(systemName: symbol).font(.system(size: Theme.indent, weight: .medium))
                }
            }
        }
        .buttonStyle(
            QuietButtonStyle(
                size: CGSize(width: Theme.railTile.width, height: Theme.callTab), radius: Theme.siteRadius)
        )
        .background(theme.field, in: RoundedRectangle(cornerRadius: Theme.siteRadius))
        .accessibilityLabel("Edit address")
        .accessibilityValue(
            site.map {
                Text(verbatim: $0.secure ? $0.authority : "\(String(localized: "Not secure")), \($0.authority)")
            }
                ?? Text(verbatim: "")
        )
        .accessibilityIdentifier("railAddress")
        .help(site.map { Text(verbatim: $0.authority) } ?? Text("Edit address"))
        .overlay(alignment: .topTrailing) {
            if let permission {
                Button(action: details) {
                    Image(systemName: permission.symbol)
                        .font(.system(size: Theme.gap, weight: .bold))
                        .foregroundStyle(theme.surface)
                        .frame(width: Theme.indent, height: Theme.indent)
                        .background(theme.accent, in: Circle())
                }
                .buttonStyle(.plain)
                .offset(x: Theme.compact, y: -Theme.compact)
                .accessibilityLabel(Text(permission.name))
                .help(Text(permission.name))
            }
        }
    }
}

#if DEBUG
    #Preview {
        SiteTile(
            page: FakePage.website().navigation, symbol: "magnifyingglass", remembered: false, open: {}, details: {}
        )
        .padding()
    }
    #Preview("Start page") {
        SiteTile(page: nil, symbol: "magnifyingglass", remembered: false, open: {}, details: {}).padding()
    }
#endif
