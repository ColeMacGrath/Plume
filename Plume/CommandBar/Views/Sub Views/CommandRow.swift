import SwiftUI

/// A single result with the trusted authority outside the title.
struct CommandRow: View {
    /// The displayed action.
    let item: CommandMatch
    /// Whether Return activates this result.
    let selected: Bool
    /// Activates this result without writing into the field.
    let choose: () -> Void
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        Button(action: choose) {
            HStack(spacing: Theme.space) {
                Image(systemName: item.symbol)
                    .foregroundStyle(theme.accent)
                    .frame(width: Theme.outer)
                    .accessibilityHidden(true)
                Text(verbatim: item.title).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if !item.host.isEmpty {
                    Text(verbatim: item.host).font(Theme.host)
                        .lineLimit(1).truncationMode(.middle)
                        .frame(maxWidth: Theme.commandHost, alignment: .trailing)
                        .layoutPriority(1)
                }
                Text(verbatim: item.source).foregroundStyle(theme.muted)
                    .font(.callout).fixedSize()
                Image(systemName: "return").opacity(selected ? 1 : 0).accessibilityHidden(true)
            }
            .padding(.horizontal, Theme.group)
            .frame(height: Theme.commandRow)
            .background(selected ? theme.selected : .clear, in: RoundedRectangle(cornerRadius: Theme.space))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
