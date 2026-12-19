import SwiftUI

/// A compact reading surface whose title and actions cannot be supplied by the website.
struct PeekView<Actions: View>: View {
    /// The isolated document.
    let model: PeekModel
    /// Returns to the originating window or moves to the next incoming link.
    let dismiss: () -> Void
    /// Explicit choices for opening a fresh tab.
    @ViewBuilder let actions: (WebAddress) -> Actions
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        let status = model.page
        VStack(spacing: 0) {
            HStack(spacing: Theme.space) {
                Button("Dismiss", systemImage: "xmark", action: dismiss)
                    .keyboardShortcut(.cancelAction)
                    .labelStyle(.iconOnly).help("Dismiss")
                    .accessibilityIdentifier("dismissPeek")
                switch status.location {
                case .web(let address, let secure):
                    Image(systemName: secure ? "lock" : "exclamationmark.triangle")
                        .accessibilityLabel(secure ? Text("Secure") : Text("Not secure"))
                    Text(verbatim: address.authority).font(Theme.body.weight(.semibold))
                        .lineLimit(1).truncationMode(.head).help(Text(verbatim: address.authority))
                        .accessibilityIdentifier("previewAuthority")
                case .empty, .local:
                    Text(verbatim: model.link.address.authority)
                        .lineLimit(1).truncationMode(.head)
                }
                Spacer(minLength: 0)
                if let address = model.destination {
                    actions(address).tint(theme.accent)
                } else if !model.unavailable, status.failure == nil, !status.failed {
                    if !model.ready || status.isLoading {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("Not secure").foregroundStyle(theme.muted)
                    }
                }
            }
            .buttonStyle(.glass)
            .foregroundStyle(theme.ink)
            .padding(.horizontal, Theme.indent)
            .frame(height: Theme.header)
            .background(theme.surface)
            ZStack {
                Theme.page
                PeekDocument(model: model)
                if model.unavailable || status.failure != nil || status.failed {
                    theme.surface
                    Label("This preview couldn’t load.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(theme.ink).padding(Theme.margin)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
        }
        .privacySensitive()
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .onDisappear { model.close() }
    }
}
