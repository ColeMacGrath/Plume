import SwiftUI

/// What a file on screen may do, with the same choices as the buttons in the sidebar on the Mac.
struct FileCard: View {
    /// The open file.
    let file: LocalHTMLPage
    /// The window.
    let stage: Stage

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                TouchIcon(tab: stage.browser.tab, side: 34)
                Text(verbatim: file.name).font(.headline).lineLimit(2).truncationMode(.middle)
            }
            row("File permissions", symbol: "lock.shield") { file.reviewing = true }
            if file.folder == nil {
                row("Choose asset folder…", symbol: "folder.badge.plus") {
                    stage.closeCard()
                    file.choosing = true
                }
            } else {
                row("Disconnect folder", symbol: "folder.badge.minus") {
                    stage.closeCard()
                    file.restrict()
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ title: LocalizedStringKey, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).labelReservedIconWidth(28)
                .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
    }
}
