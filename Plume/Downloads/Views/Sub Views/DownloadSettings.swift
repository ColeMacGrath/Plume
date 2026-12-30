import SwiftUI

/// The Downloads section of Settings → General: where verified files go and whether to ask each time.
struct DownloadSettings: View {
    /// The shared download folder used by every window.
    let location: DownloadLocation
    @Environment(\.plumeTheme) private var theme
    @State private var choosing = false

    var body: some View {
        @Bindable var location = location
        Section {
            LabeledContent("Save downloads to") {
                ChoiceMenu(selected: location.custom ? 1 : 0) {
                    Button {
                        location.useDownloads()
                    } label: {
                        Label("Downloads", systemImage: "arrow.down.circle")
                    }
                    if location.custom {
                        Button {
                        } label: {
                            Label {
                                Text(verbatim: location.folderName)
                            } icon: {
                                Image(systemName: "folder")
                            }
                        }
                    }
                    Divider()
                    Button("Other…") { choosing = true }
                    Button("Show in Finder") { Task { await location.reveal() } }
                } label: {
                    Label {
                        Text(verbatim: location.folderName)
                    } icon: {
                        Image(systemName: location.custom ? "folder" : "arrow.down.circle")
                    }
                }
                .accessibilityLabel(Text("Save downloads to"))
                .accessibilityValue(Text(verbatim: location.folderName))
                .accessibilityIdentifier("downloadFolder")
                .disabled(choosing)
            }
            Toggle("Ask where to save each download", isOn: $location.asks)
                .toggleStyle(.switch)
                .accessibilityIdentifier("downloadAsks")
            Toggle("Open downloaded PDFs in Preview", isOn: $location.opensPDFs)
                .toggleStyle(.switch)
                .accessibilityIdentifier("downloadOpenPDFs")
        } header: {
            Text("Downloads")
        } footer: {
            VStack(alignment: .leading, spacing: Theme.compact) {
                Text(
                    "Plume keeps downloads quarantined. Only verified PDFs you request in ordinary windows can open automatically."
                )
                if location.unreachable {
                    Label(
                        "Plume couldn’t reach this folder last time and asked where to save instead.",
                        systemImage: "exclamationmark.triangle"
                    )
                    .transition(.opacity)
                }
            }
            .font(.callout)
            .foregroundStyle(theme.ink)
            .animation(.smooth, value: location.unreachable)
        }
        .task(id: choosing) {
            guard choosing else { return }
            defer { choosing = false }
            await location.choose()
        }
    }
}

#if DEBUG
    #Preview {
        Form { DownloadSettings(location: DownloadLocation(defaults: nil)) }
            .formStyle(.grouped)
    }
#endif
