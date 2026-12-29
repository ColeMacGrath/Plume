import SwiftUI

/// Makes the page larger or smaller.
///
/// Plume remembers it for the site.
struct TextSizeCard: View {
    /// The window.
    let stage: Stage

    var body: some View {
        if let page = stage.browser.tab.page {
            HStack(spacing: 14) {
                Button {
                    page.changeZoom?(-1)
                } label: {
                    Image(systemName: "minus").frame(minWidth: 40, minHeight: 32)
                }
                .disabled(page.zoom == SiteZoom.levels.first)
                .accessibilityLabel("Zoom Out")
                Button {
                    page.changeZoom?(0)
                } label: {
                    Text(Double(page.zoom) / 100, format: .percent).monospacedDigit().frame(
                        maxWidth: .infinity, minHeight: 32)
                }
                .accessibilityHint("Actual Size")
                Button {
                    page.changeZoom?(1)
                } label: {
                    Image(systemName: "plus").frame(minWidth: 40, minHeight: 32)
                }
                .disabled(page.zoom == SiteZoom.levels.last)
                .accessibilityLabel("Zoom In")
            }
            .font(.headline)
            .buttonStyle(.glass)
            .buttonBorderShape(.capsule)
            .padding(18)
        }
    }
}

#if DEBUG
    #Preview {
        TouchPreview { TextSizeCard(stage: $0) }
    }
#endif
