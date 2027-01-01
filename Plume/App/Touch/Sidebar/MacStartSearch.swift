import SwiftUI

/// The search field of the start page in the Mac style, which hands its place to the search card.
struct MacStartSearch: View {
    /// The window.
    let stage: Stage
    /// Whether this start page belongs to the tab in use.
    let isCurrent: Bool
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        Button {
            stage.open(.search)
        } label: {
            Label("Search or enter address", systemImage: "magnifyingglass")
                .labelReservedIconWidth(Theme.margin)
                .font(Theme.date)
                .padding(.horizontal, Theme.outer)
                .frame(maxWidth: .infinity, minHeight: Theme.search, alignment: .leading)
                .background(theme.field, in: .capsule)
                .overlay { Capsule().strokeBorder(theme.divider) }
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .opacity(isCurrent && stage.card == .search ? 0 : 1)
        .onGeometryChange(for: CGRect.self) {
            $0.frame(in: .named(StageView.space))
        } action: {
            if isCurrent { stage.startField = $0 }
        }
    }
}
