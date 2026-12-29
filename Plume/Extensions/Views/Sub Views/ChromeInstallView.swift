import SwiftUI

/// Follows one Chrome Web Store installation from download to the person’s decision.
struct ChromeInstallView: View {
    /// The app’s installer.
    let store: ChromeStore
    @Environment(\.plumeTheme) private var theme

    /// The installed version that a reviewed one would replace.
    private func earlier(_ item: ChromeStore.Item) -> ChromeExtension? {
        store.items.first { $0.id == item.id && $0.details.version != item.details.version }?.details
    }

    private var asking: Bool {
        if case .review = store.phase { true } else { false }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space) {
            switch store.phase {
            case .idle:
                EmptyView()
            case .downloading(let percent):
                ProgressView(value: Double(percent), total: 100) { Text("Downloading extension…") }
            case .checking:
                ProgressView { Text("Checking signature…") }.frame(maxWidth: .infinity)
            case .review(let item), .adding(let item):
                review(item)
            case .failed(let issue):
                Label("Couldn’t add this extension", systemImage: "puzzlepiece.extension").font(.headline)
                Text(Self.explanation(issue)).foregroundStyle(theme.muted)
            }
            HStack {
                Spacer()
                switch store.phase {
                case .review(let item):
                    Button("Cancel", role: .cancel) { store.cancel() }.keyboardShortcut(.cancelAction)
                    Button(earlier(item) == nil ? "Add Extension" : "Update Extension") { store.add() }
                        .prominent().agrees()
                case .adding:
                    ProgressView().controlSize(.small).accessibilityLabel("Adding extension…")
                case .failed:
                    Button("Done") { store.cancel() }.keyboardShortcut(.defaultAction)
                case .idle, .downloading, .checking:
                    Button("Cancel", role: .cancel) { store.cancel() }.keyboardShortcut(.cancelAction)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(Theme.outer)
        .frame(width: Theme.commandHeight)
        // The download can end under the pointer, so the wait starts with the question and not with the sheet.
        .delaysAnswers(shown: asking)
        .interactiveDismissDisabled()
        .accessibilityIdentifier("chromeInstall")
    }

    @ViewBuilder private func review(_ item: ChromeStore.Item) -> some View {
        let earlier = earlier(item)
        HStack(spacing: Theme.space) {
            ChromeIcon(data: item.icon)
            VStack(alignment: .leading) {
                (earlier == nil ? Text("Add “\(item.details.name)”?") : Text("Update “\(item.details.name)”?"))
                    .font(.headline)
                Text("Signed by the Chrome Web Store · \(item.details.version)")
                    .font(.callout).foregroundStyle(theme.muted)
            }
        }
        if !item.details.summary.isEmpty { Text(verbatim: item.details.summary) }
        if let added = earlier.flatMap({ item.details.added(since: $0) }) {
            Text("New in this version:").font(.subheadline.weight(.semibold))
            ChromeAccessList(details: added, complete: true)
        }
        Text("It can:").font(.subheadline.weight(.semibold))
        ChromeAccessList(details: item.details)
        Text(
            "It works in Chromium tabs in every space, never in private windows or WebKit tabs. Open Chromium pages reload now, so finish forms and calls first."
        )
        .font(.callout).foregroundStyle(theme.muted)
    }

    /// Explains a failure without technical details.
    ///
    /// - Parameter issue: Why the installation stopped.
    /// - Returns: What happened and, where possible, what to do.
    static func explanation(_ issue: ChromeStore.Issue) -> LocalizedStringKey {
        switch issue {
        case .network: "The Chrome Web Store didn’t answer. Check your connection and try again."
        case .policy:
            "An extension works in every space, but your proxy rules block the Chrome Web Store or don’t agree on one proxy for it. Change them in Settings → Privacy → Proxy."
        case .signature: "This file isn’t signed by the Chrome Web Store for this extension. Nothing was installed."
        case .damaged: "Plume couldn’t read this extension."
        case .retired: "It was made for an older extension system that Chrome no longer runs either."
        case .newer: "It needs a newer version of Chromium. Update Plume and try again."
        case .conflict: "It wants to control connections or site settings, which Plume keeps under your control."
        case .older: "The store offered an older version than the one you have. Nothing changed."
        case .changed: "Your proxy rules changed during the download, so Plume stopped it. Try again."
        case .full: "Plume can run up to 256 Chrome extensions. Turn one off or remove one first."
        case .storage: "Chromium couldn’t save this extension. Try again."
        }
    }
}
