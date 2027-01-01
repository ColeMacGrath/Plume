import SwiftUI

/// The search field of the start page on the Mac, which hands its place to the command bar.
struct StartSearch: View {
    /// The part of the page that listens to the keyboard.
    var focus: FocusState<StartFocus?>.Binding
    /// Whether the shelf below has anything to go to.
    let hasPins: Bool
    /// Validates and starts an explicit visit.
    let submit: (String) -> Bool
    /// Takes words that mean something to Plume itself, before the text becomes an address or a search.
    var intercept: (String) -> Bool = { _ in false }
    /// Opens this window’s command bar from the clicked field and its local draft.
    var open: ((CGRect, String) -> Void)?
    /// Hides the original field while the command bar is using its place.
    var searching = false

    @Environment(\.plumeTheme) private var theme
    @State private var draft = ""
    @State private var rejected = false

    var body: some View {
        let focused = focus.wrappedValue == .search
        HStack(spacing: Theme.group) {
            Image(systemName: "magnifyingglass").accessibilityHidden(true)
            SearchField(
                draft: $draft, send: { if intercept(draft) { draft = "" } else { rejected = !submit(draft) } },
                down: {
                    guard hasPins else { return false }
                    focus.wrappedValue = .shelf
                    return true
                },
                cancel: {
                    if draft.isEmpty { focus.wrappedValue = nil }
                    draft = ""
                }
            )
            .focused(focus, equals: .search)
            .onChange(of: draft) { rejected = false }
            if !draft.isEmpty, SearchProviders.shared.resolve(draft)?.search == true,
                let host = SearchProviders.shared.provider(for: draft)?.host
            {
                Text(verbatim: host).font(.callout).lineLimit(1).truncationMode(.head)
            } else {
                Text(verbatim: "⌘T").foregroundStyle(theme.muted).accessibilityHidden(true)
            }
        }
        .font(Theme.date)
        .padding(.horizontal, Theme.outer)
        .frame(height: Theme.search)
        .background(theme.field, in: Capsule())
        .overlay {
            if let open {
                GeometryReader { field in
                    Color.clear.contentShape(Capsule())
                        .onTapGesture { open(field.frame(in: .global), draft) }
                        .accessibilityHidden(true)
                }
            }
        }
        .overlay {
            Capsule().strokeBorder(
                focused ? theme.accent : theme.divider, lineWidth: focused ? Theme.hair : Theme.rule
            )
            .allowsHitTesting(false)
        }
        .overlay(alignment: .bottom) {
            if rejected, !SearchProviders.shared.lacksEngine(for: draft) {
                Text("Check the address and try again.")
                    .offset(y: Theme.outer)
            }
        }
        .opacity(searching ? 0 : 1)
    }
}
