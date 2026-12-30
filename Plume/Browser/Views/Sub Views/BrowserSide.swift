import SwiftUI

/// One native site header and its document, shielded until the side becomes active.
struct BrowserSide: View {
    /// The document on this side.
    let model: BrowserModel
    /// Whether this side owns keyboard, pointer and address.
    let active: Bool
    /// Whether this is the leading pane.
    let start: Bool
    /// Whether a quit warning owns the window.
    let covered: Bool
    /// Whether another native decision owns input.
    let blocked: Bool
    /// The current permission question, if any.
    let prompt: UUID?
    /// Changes which side owns the address.
    let switchSide: () -> Void
    /// Leaves the active tab open on its own.
    let separate: () -> Void
    /// Retries the active page.
    let retry: () -> Void
    /// Closes the active tab after its page stopped.
    let closeTab: () -> Void
    /// Opens the feather game from a page that can’t load.
    let play: () -> Void
    @Environment(\.plumeTheme) private var theme
    @Environment(\.documentInset) private var inset

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Theme.gap) {
                Button {
                    if !active { switchSide() }
                } label: {
                    HStack(spacing: Theme.gap) {
                        Image(systemName: active ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(active ? theme.accent : theme.muted)
                        SiteIdentity(location: model.navigation.location)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .accessibilityAddTraits(active ? .isSelected : [])
                .accessibilityIdentifier(start ? "firstSide" : "secondSide")
                .help(active ? Text("Active page") : Text("Activate this page"))
                if active {
                    Button("Leave split view", systemImage: "rectangle") { separate() }
                        .labelStyle(.iconOnly).help("Leave split view")
                }
            }
            .buttonStyle(.plain)
            .disabled(blocked)
            .foregroundStyle(theme.ink)
            .padding(.horizontal, Theme.inset)
            .padding(.leading, start && inset == 0 ? Theme.trafficLights : 0)
            .frame(height: Theme.header)
            .background(theme.surface)
            .overlay(alignment: .bottom) {
                Rectangle().fill(active ? theme.accent : theme.divider).frame(height: active ? 3 : Theme.rule)
            }
            BrowserView(
                model: model, covered: covered, inTransit: !active || blocked,
                retry: retry, closeTab: closeTab, play: play, deviceQuestion: active ? prompt : nil
            ) { EmptyView() }
            .id(ObjectIdentifier(model))
            .environment(\.documentInset, 0)
            .clipped()
            .allowsHitTesting(active && !blocked)
            .accessibilityHidden(true, isEnabled: !active || blocked)
            .overlay {
                if !active {
                    Button(action: switchSide) {
                        theme.shade.opacity(0.22).contentShape(Rectangle())
                    }
                    .accessibilityLabel("Activate this page")
                    .buttonStyle(.plain)
                    .disabled(blocked)
                }
            }
        }
        .frame(minWidth: Theme.sidebar, maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .background(theme.surface)
        .ignoresSafeArea(.container, edges: .top)
    }
}
