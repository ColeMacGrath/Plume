import SwiftUI

/// Inspects a remembered location grant without opening or contacting the website.
@available(macOS 27, *)
struct LocationAccess: View {
    /// The ordinary space that owns the saved choices.
    let model: SitePanelModel
    @State private var input = ""
    @State private var checked: String?
    @FocusState private var editing: Bool

    private func check() {
        guard !input.isEmpty else { return }
        checked = model.locationAuthority(input)
        editing = false
        if checked != nil { input = "" }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.group) {
            Label("Remembered sites", systemImage: "location")
                .font(Theme.heading)
            Text("Check a site without visiting it. Include the port if the site uses one.")
            HStack {
                TextField("Site name", text: $input)
                    .accessibilityLabel("Site name")
                    .accessibilityIdentifier("locationSite")
                    .textFieldStyle(.bordered)
                    .autocorrectionDisabled()
                    .focused($editing)
                    .onSubmit(check)
                Button("Check", action: check)
            }
            .controlSize(.large)
            if model.locationError {
                Text("Location settings unavailable. Saved choices may return next time.")
                Button("Retry") { model.retryLocation() }
            } else if !model.locationReady {
                ProgressView("Loading site permissions…")
            } else if let site = checked, input.isEmpty {
                Text(verbatim: site)
                    .font(Theme.host)
                    .textSelection(.enabled)
                if let duration = model.locationDuration(for: site) {
                    switch duration {
                    case .until(let end):
                        Text("Until \(end, format: .dateTime.hour().minute().month().day())")
                    case .untilReset: Text("Until reset")
                    }
                    Text("Removing access closes pages using this permission. Save edits first.")
                    Button("Remove location access", role: .destructive) {
                        model.forgetLocation(site)
                    }
                } else {
                    Text("No remembered location access for this site.")
                }
            } else if !input.isEmpty && !editing {
                Text("Enter a site name or an HTTPS address.")
            }
            Spacer(minLength: 0)
        }
        .padding(Theme.outer)
        .frame(
            minWidth: Theme.inspector.lowerBound, idealWidth: Theme.inspectorSize.width,
            maxWidth: Theme.inspector.upperBound, minHeight: Theme.inspectorSize.height, alignment: .topLeading
        )
        .fixedSize(horizontal: false, vertical: true)
        .task {
            if await model.prepareLocation() { model.expireLocations() }
        }
        .onDisappear {
            input = ""
            checked = nil
        }
    }
}

#if DEBUG
    #Preview {
        if #available(macOS 27, *) { LocationAccess(model: SitePanelModel()) }
    }
#endif
