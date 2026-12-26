import SwiftUI

/// Asks before the first search phrase goes to Google, and keeps the answer within reach afterwards.
///
/// Nothing is sent while the question is open. The App Store requires this permission.
struct SuggestionChoice: View {
    /// The saved answer, or nil until the person gives one.
    @Binding var allowed: Bool?
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            if allowed == nil {
                Text("Get search suggestions from Google?").font(Theme.questionTitle)
                Text("Plume sends search phrases of two or more words to Google while you type.")
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: Theme.space) {
                    Button("Not Now") { allowed = false }
                        .accessibilityIdentifier("refuseSuggestions")
                    Button("Allow") { allowed = true }
                        .accessibilityIdentifier("allowSuggestions")
                }
                .buttonStyle(.glass)
            } else {
                Toggle("Google suggestions", isOn: Binding(get: { allowed == true }, set: { allowed = $0 }))
                    .toggleStyle(.switch)
                    .accessibilityIdentifier("suggestions")
                Text("Sends search phrases of two or more words to Google while you type.")
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(Theme.note)
        .foregroundStyle(theme.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.space)
        .background(theme.surface, in: .rect(cornerRadius: Theme.inset))
    }
}

#if DEBUG
    #Preview("Question") { SuggestionChoice(allowed: .constant(nil)).padding() }
    #Preview("Answered") { SuggestionChoice(allowed: .constant(true)).padding() }
#endif
