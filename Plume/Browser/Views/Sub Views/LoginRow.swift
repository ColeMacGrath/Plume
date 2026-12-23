import SwiftUI

/// One choice under a sign-in field.
struct LoginRow: View {
    /// The account name or the command.
    let title: Text
    /// The site it belongs to.
    let detail: Text
    /// The leading symbol.
    let symbol: String
    /// Whether the arrow keys chose this row.
    let selected: Bool
    /// What the row does.
    let action: () -> Void
    @Environment(\.plumeTheme) private var theme
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.inset) {
                Image(systemName: symbol)
                    .foregroundStyle(theme.accent)
                    .frame(width: Theme.icon)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    title.font(Theme.body.weight(.medium))
                    detail.font(.caption).foregroundStyle(selected || hovering ? theme.ink : theme.muted)
                        .truncationMode(.head)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.gap)
            .frame(maxWidth: .infinity, minHeight: Theme.commandRow)
            .background(theme.accent.opacity(selected || hovering ? 0.16 : 0), in: .rect(cornerRadius: Theme.gap))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

#if DEBUG
    #Preview("Login") {
        LoginRow(
            title: Text(verbatim: "robin"), detail: Text(verbatim: "birds.example"),
            symbol: "person.crop.circle", selected: true
        ) {}
        .frame(width: Theme.question)
    }
#endif
