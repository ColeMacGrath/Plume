import SwiftUI

/// Chooses the engine that opens a space's pages unless a site has its own choice.
struct EngineSettings: View {
    /// The space's engine rules.
    @Bindable var choice: EngineChoice
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space) {
            Label("Browser engine", systemImage: "square.2.layers.3d").font(Theme.questionTitle)
            Picker("Open pages with", selection: $choice.standard) {
                ForEach(EngineKind.allCases, id: \.self) { kind in
                    Text(kind.title).tag(kind)
                }
            }
            .pickerStyle(.segmented)
            .disabled(!choice.available)
            .accessibilityIdentifier("defaultEngine")
            if choice.available {
                Text(
                    "Use Page → Engine for This Site to set an exception. Option-Command-E reopens one tab. Save your work first. Sign-ins and forms stay with the original engine."
                )
                .foregroundStyle(theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Chromium isn’t included in this copy of Plume.").foregroundStyle(theme.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
