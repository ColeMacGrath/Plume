import SwiftUI

/// The spaces of a window in a popover, with a way to edit them in Settings.
struct SpaceChooser: View {
    /// Spaces ordered by the directory.
    let spaces: [SpaceListing]
    /// The active space in this window.
    let selected: UUID?
    /// Requests a switch through the directory, or nil while switching is unavailable.
    let choose: ((UUID) -> Void)?
    /// Shows private browsing where it is one of the spaces of a window.
    var showPrivate: (() -> Void)?
    /// Opens the Spaces page in Settings.
    let manage: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        let step = Theme.tab + Theme.hair
        VStack(spacing: Theme.compact) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: Theme.hair) {
                        ForEach(spaces) { space in row(space).id(space.id) }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Spaces")
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: min(CGFloat(spaces.count), 8.5) * step)
                .onAppear { if let selected { proxy.scrollTo(selected) } }
            }
            .disabled(choose == nil)
            if let showPrivate {
                Button {
                    dismiss()
                    showPrivate()
                } label: {
                    HStack(spacing: Theme.tabRadius) {
                        Image(systemName: "theatermasks.fill").frame(width: Theme.icon)
                        Text("Private").fontWeight(selected == nil ? .semibold : .regular)
                        Spacer(minLength: 0)
                        if selected == nil {
                            Image(systemName: "checkmark").foregroundStyle(theme.accent).accessibilityHidden(true)
                        }
                    }
                    .padding(.horizontal, Theme.inset)
                }
                .accessibilityAddTraits(selected == nil ? .isSelected : [])
                .accessibilityIdentifier("privateSpace")
            }
            Divider().padding(.horizontal, Theme.gap)
            Button {
                dismiss()
                manage()
            } label: {
                HStack(spacing: Theme.tabRadius) {
                    Image(systemName: "gearshape").frame(width: Theme.icon)
                    Text("Manage spaces")
                }
                .padding(.horizontal, Theme.inset)
            }
            .accessibilityIdentifier("manageSpaces")
        }
        .buttonStyle(QuietRowStyle())
        .padding(Theme.gap)
        .frame(width: Theme.sidebar)
    }

    private func row(_ space: SpaceListing) -> some View {
        let active = space.id == selected
        return Button {
            dismiss()
            if !active { choose?(space.id) }
        } label: {
            HStack(spacing: Theme.tabRadius) {
                SpaceBadge(icon: space.icon)
                    .foregroundStyle(space.tint.color.readable(in: scheme))
                    .frame(width: Theme.icon)
                    .accessibilityHidden(true)
                Text(verbatim: space.name)
                    .fontWeight(active ? .semibold : .regular)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
                if active { Image(systemName: "checkmark").foregroundStyle(theme.accent).accessibilityHidden(true) }
            }
            .padding(.horizontal, Theme.inset)
        }
        .accessibilityLabel(Text(verbatim: space.name))
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("spaceChoice")
        .help(Text(verbatim: space.name))
    }
}

#if DEBUG
    #Preview { SpaceChooser(spaces: [], selected: nil, choose: nil, manage: {}) }
#endif
