import SwiftUI

/// The browser’s own site label and exit control above a full-screen website.
struct FullScreenNotice: View {
    /// The top page’s checked host and port, even if an embedded player started the presentation.
    let site: String
    /// Whether WebKit has transport evidence for the whole page.
    let secure: Bool
    /// Closes the presentation through the engine.
    let exit: () -> Void

    private var wrappedSite: String {
        // Keep the suffix and port together. Only split a label if it cannot fit on a line.
        var lines: [String] = []
        var line = ""
        for label in site.split(separator: ".", omittingEmptySubsequences: false).reversed() {
            let piece = String(label) + (line.isEmpty ? "" : ".")
            if !line.isEmpty && piece.count + line.count > 38 {
                lines.append(line)
                line = ""
            }
            line = piece + line
        }
        lines.append(line)
        // SwiftUI may otherwise insert visible hyphens into the address.
        return lines.reversed().map { $0.map(String.init).joined(separator: "\u{200B}") }.joined(separator: "\n")
    }

    var body: some View {
        HStack(spacing: Theme.indent) {
            VStack(alignment: .leading, spacing: Theme.hair) {
                HStack {
                    Text("Top page", comment: "The containing site, which may embed a player from another site.")
                    if !secure {
                        Label("Not secure", systemImage: "exclamationmark.triangle")
                            .font(Theme.body.weight(.semibold))
                            .foregroundStyle(.primary)
                            .background(.background)
                    }
                }
                .font(Theme.body)
                Text(verbatim: wrappedSite)
                    .font(Theme.host)
                    .frame(maxWidth: Theme.line, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(Text(verbatim: site))
                    .accessibilityIdentifier("fullScreenSite")
            }
            Button("Exit full screen (Esc)", systemImage: "arrow.down.right.and.arrow.up.left", action: exit)
                .keyboardShortcut(.cancelAction)
                .buttonStyle(.glass)
                .controlSize(.large)
                .fixedSize()
        }
        .padding(.leading, Theme.margin)
        .padding(.trailing, Theme.inset)
        .padding(.vertical, Theme.inset)
        .background(.background, in: .rect(cornerRadius: Theme.noticeRadius))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("fullScreenNotice")
    }
}

#if DEBUG
    #Preview("Top page") { FullScreenNotice(site: "gallery.example", secure: true, exit: {}) }
    #Preview("No transport evidence") { FullScreenNotice(site: "gallery.example:8443", secure: false, exit: {}) }
    #Preview("Long host") {
        FullScreenNotice(
            site: String(repeating: "wetlands.", count: 20) + "gallery.example:8443", secure: false, exit: {}
        )
        .preferredColorScheme(.dark)
    }
#endif
