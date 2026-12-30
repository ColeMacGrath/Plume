import SwiftUI

/// The websites of a space that save files without a question, each with a way to take that back.
struct TrustedDownloads: View {
    /// The choices of the space on screen.
    let trust: DownloadTrust

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            Label("Downloads without asking", systemImage: "arrow.down.circle").font(Theme.questionTitle)
            if trust.failedSite != nil { Text("Couldn’t save this change. Try again.") }
            ForEach(trust.sites.sorted(), id: \.self) { site in
                Divider()
                HStack {
                    Text(verbatim: site).font(Theme.host).textSelection(.enabled)
                    Spacer()
                    Button("Remove") { trust.set(site, allow: false) }
                        .disabled(trust.saving)
                        .accessibilityHint(Text(verbatim: site))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#if DEBUG
    #Preview {
        let trust = DownloadTrust(read: { ["birds.example", "shore.example"] })
        TrustedDownloads(trust: trust).padding().task { await trust.prepare() }
    }
#endif
