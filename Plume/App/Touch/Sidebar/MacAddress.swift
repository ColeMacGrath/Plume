import SwiftUI

/// The title and the site, like the address card on the Mac.
struct MacAddress: View {
    /// The window.
    let stage: Stage
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        let tab = stage.browser.tab
        HStack(spacing: 0) {
            if tab.isBlank {
                MacSymbol(symbol: "magnifyingglass").accessibilityHidden(true)
            } else {
                Button {
                    stage.open(.site)
                } label: {
                    TouchIcon(tab: tab, side: 20).frame(width: 44, height: 44).contentShape(.rect)
                }
                .accessibilityLabel("Site settings")
            }
            Button {
                stage.open(.search)
            } label: {
                VStack(alignment: .leading, spacing: 1) {
                    if tab.isBlank {
                        Text("Search or URL").font(.subheadline).muted()
                    } else {
                        Text(tab.title).font(.subheadline.weight(.medium))
                        Group {
                            if tab.isInsecure, typeSize > .large {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("Not secure").foregroundStyle(theme.hangUp).lineLimit(nil)
                                    Text(tab.host).truncationMode(.head)
                                }
                            } else if tab.isInsecure {
                                OpenHost(authority: tab.host)
                            } else {
                                Text(tab.file == nil ? tab.host : String(localized: "Local HTML"))
                                    .truncationMode(.head)
                            }
                        }
                        .font(.caption.weight(.medium)).muted()
                    }
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .contentShape(.rect)
            }
            .accessibilityHint("Search or enter address")
            if !tab.isBlank {
                PlacedButton(stage: stage) { point in
                    if tab.isLoading { tab.stop() } else { stage.reload(from: point) }
                } label: {
                    MacSymbol(symbol: tab.isLoading ? "xmark" : "arrow.clockwise")
                }
                .accessibilityLabel(tab.isLoading ? "Stop" : "Reload")
            }
        }
        .buttonStyle(.plain)
        .background(.background.opacity(0.55), in: .rect(cornerRadius: 14))
        .contentShape(.contextMenuPreview, .rect(cornerRadius: 14))
        .contextMenu { AddressMenu(stage: stage) }
        // Pulled over the page, the address takes its page to one half.
        .modifier(SidebarLift(tab: tab, stage: stage))
        .overlay(alignment: .bottomLeading) {
            GeometryReader { proxy in
                Capsule().fill(stage.browser.space.color)
                    .frame(width: max(0, (proxy.size.width - 20) * max(tab.progress, 0.06)), height: 2)
                    .position(x: 10 + (proxy.size.width - 20) * max(tab.progress, 0.06) / 2, y: proxy.size.height - 2)
                    .opacity(tab.isLoading ? 1 : 0)
                    .animation(.easeOut(duration: 0.3), value: tab.progress)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

#if DEBUG
    #Preview {
        TouchPreview { MacAddress(stage: $0) }
    }
#endif
