import SwiftUI

/// The answers that save a file: for this site from now on, or only this time.
struct SaveChoices: View {
    /// Whether the site can be trusted with later files.
    ///
    /// An app, an installer or a script never offers it.
    let remembers: Bool
    /// Receives whether later files from this site save without a question.
    let save: (_ always: Bool) -> Void

    var body: some View {
        if remembers {
            HStack(spacing: Theme.compact) {
                Button("Save and don’t ask again") { save(true) }
                    .lineLimit(1)
                    .fixedSize()
                    .accessibilityIdentifier("saveAlways")
                ChoiceMenu {
                    Button("Save only this time", systemImage: "arrow.down.to.line") { save(false) }
                } label: {
                    EmptyView()
                }
                .accessibilityLabel("More ways to save")
                .accessibilityIdentifier("saveOptions")
            }
            .agrees()
        } else {
            Button("Save") { save(false) }.agrees()
        }
    }
}

#if DEBUG
    #Preview("Can remember") { SaveChoices(remembers: true) { _ in }.buttonStyle(.glass).delaysAnswers().padding() }
    #Preview("Always asks") { SaveChoices(remembers: false) { _ in }.buttonStyle(.glass).delaysAnswers().padding() }
#endif
