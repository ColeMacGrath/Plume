import SwiftUI

/// The Downloads symbol inside a ring that fills while files arrive.
///
/// Only this view follows the progress, so the button around it stays still.
struct DownloadRing: View {
    /// The window’s downloads.
    let model: DownloadsModel
    /// Side of the ring.
    var side = Theme.outer
    /// Thickness of the ring.
    var line = Theme.hair
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        ZStack {
            Image(systemName: "arrow.down.to.line")
            if let progress = model.progress {
                Circle().stroke(theme.divider, lineWidth: Theme.rule)
                Circle().trim(from: 0, to: max(0.03, progress))
                    .stroke(theme.accent, style: StrokeStyle(lineWidth: line, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
        }
        .frame(width: side, height: side)
    }
}

#if DEBUG
    #Preview { DownloadRing(model: DownloadsModel.example()).padding() }
#endif
