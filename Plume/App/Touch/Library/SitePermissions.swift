import SwiftUI

/// The choices that sites in one space were given.
struct SitePermissions: View {
    /// The spaces and their storage.
    let sessions: WindowSessions
    /// The name of that space, while private tabs cover it.
    let coveredSpace: String?
    @State private var input = ""
    @State private var pending: String?
    @State private var isInvalid = false

    var body: some View {
        let exceptions = sessions.httpExceptions
        Form {
            if let coveredSpace {
                Section {
                    Label(
                        "These choices belong to \(coveredSpace). Private tabs never save any.",
                        systemImage: "theatermasks")
                }
            }
            Section {
                HStack {
                    TextField("Host or HTTP address", text: $input)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .onChange(of: input) { isInvalid = false }
                        .onSubmit(review)
                    Button("Add", action: review).disabled(input.isEmpty || exceptions.busy)
                }
                if isInvalid {
                    Text(
                        "Enter one device on your own network, with an optional port. Leave out paths, passwords and query strings."
                    )
                }
                if exceptions.failed {
                    Text("Couldn’t update HTTP exceptions. No exceptions will be used until this is resolved.")
                }
                ForEach(exceptions.sites.sorted(), id: \.self) { site in
                    HStack {
                        Text(verbatim: site).font(.body.monospaced()).lineLimit(1).truncationMode(.head)
                        Spacer()
                        Button("Remove") { Task { await exceptions.change(site, allow: false) } }.disabled(
                            exceptions.busy)
                    }
                }
            } header: {
                Text("HTTP exceptions").muted()
            } footer: {
                Text("Open a site’s own settings from the middle button to manage its permissions and data.").muted()
            }
            Section { LocationAccess(model: sessions.permissions).buttonStyle(.borderless) }
            if let trust = sessions.scripts?.downloads, !trust.isEmpty {
                Section { TrustedDownloads(trust: trust).buttonStyle(.borderless) }
            }
        }
        .navigationTitle("Site permissions")
        .toolbarTitleDisplayMode(.inline)
        .task {
            await exceptions.prepare()
            await sessions.scripts?.downloads.prepare()
        }
        .confirmHTTPException($pending, in: coveredSpace) { site in
            guard HTTPDestination.exception(input) == site else { return }
            let draft = input
            Task { if await exceptions.change(site, allow: true), input == draft { input = "" } }
        }
    }

    private func review() {
        guard !sessions.httpExceptions.busy, !input.isEmpty else { return }
        guard let site = HTTPDestination.exception(input) else { return isInvalid = true }
        pending = site
    }
}

#if DEBUG
    #Preview("Ordinary") {
        NavigationStack { SitePermissions(sessions: WindowSessions(), coveredSpace: nil) }
    }
    #Preview("From private tabs") {
        NavigationStack { SitePermissions(sessions: WindowSessions(), coveredSpace: "Studio") }
    }
#endif
