import SwiftUI

/// Lists the sites that sign in with a work account or a certificate without asking.
struct WorkSites: View {
    /// The space's choices.
    let saved: WorkSignIns
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            Label("Work sign-in", systemImage: "building.2").font(Theme.questionTitle)
            Text(
                "Plume asks before a site uses your Mac’s work account or a certificate. These sites no longer ask."
            )
            .foregroundStyle(theme.muted)
            .fixedSize(horizontal: false, vertical: true)
            if saved.failed { Text("Couldn’t save that change. Try again.") }
            if saved.choices.isEmpty {
                Text("No sites in this space.").foregroundStyle(theme.muted)
            }
            ForEach(saved.choices) { choice in
                Divider()
                HStack {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(verbatim: choice.site).font(Theme.host)
                        (choice.proof.name.map { Text(verbatim: $0) } ?? Text("Work account"))
                            .foregroundStyle(theme.muted)
                        if let mark = saved.mark(of: choice) {
                            Text("Fingerprint ends in \(mark)").font(.callout).foregroundStyle(theme.muted)
                        }
                    }
                    Spacer()
                    Button("Remove") { saved.remove(choice) }
                        .accessibilityHint(
                            Text(
                                verbatim: [choice.site, choice.proof.name, saved.mark(of: choice)]
                                    .compactMap(\.self).joined(separator: ", ")))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .privacySensitive()
    }
}

#if DEBUG
    #Preview("Empty") { WorkSites(saved: WorkSignIns(space: UUID(), defaults: nil)).padding() }
    #Preview("Sites") {
        let saved = WorkSignIns(space: UUID(), defaults: nil)
        saved.allow(.account, on: "intranet.example")
        saved.allow(.certificate(name: "Robin", digest: Data([1])), on: "files.example")
        return WorkSites(saved: saved).padding()
    }
#endif
