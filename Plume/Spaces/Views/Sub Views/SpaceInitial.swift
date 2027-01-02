import SwiftUI

/// The current space in the rail, which opens a popover with the others.
struct SpaceInitial: View {
    /// Spaces ordered by the directory.
    let spaces: [SpaceListing]
    /// The active space in this window.
    let selected: UUID
    /// Its display name.
    let name: String
    /// Requests a switch through the directory, or nil while switching is unavailable.
    let choose: ((UUID) -> Void)?
    /// Opens the Spaces page in Settings.
    let manage: () -> Void
    @Environment(\.plumeTheme) private var theme
    @State private var choosing = false

    var body: some View {
        Button {
            choosing.toggle()
        } label: {
            SpaceBadge(icon: spaces.first { $0.id == selected }?.icon, initial: String(name.prefix(1)).uppercased())
                .font(Theme.monogram)
                .foregroundStyle(theme.ink)
                .frame(width: Theme.initial, height: Theme.initial)
                .background(theme.selected, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $choosing, arrowEdge: .trailing) {
            SpaceChooser(spaces: spaces, selected: selected, choose: choose, manage: manage)
        }
        .accessibilityLabel("Spaces")
        .accessibilityValue(Text(verbatim: name))
        .accessibilityIdentifier("spaceInitial")
        .help(Text(verbatim: name))
    }
}

#if DEBUG
    #Preview {
        SpaceInitial(spaces: [], selected: UUID(), name: "Personal", choose: nil, manage: {}).padding()
    }
#endif
