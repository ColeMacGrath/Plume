import SwiftUI

/// A native search field and the current window's pins over the desktop.
struct StartPageView: View {
    /// The current space's display name.
    let name: String
    /// Whether pins disappear when this window closes.
    var privateWindow = false
    /// The ordered pins in this window.
    let pins: [ShelfPin]
    /// A request from the address shortcut or the sidebar.
    let focusRequest: Int
    /// The window-independent sizing preferences for the shelf.
    var tuning = ShelfTuning.compact
    /// Validates and starts an explicit visit.
    let submit: (String) -> Bool
    /// Takes words that mean something to Plume itself, before the text becomes an address or a search.
    var intercept: (String) -> Bool = { _ in false }
    /// Selects an existing pin by identity.
    let select: (ShelfPin, CGRect) -> Void
    /// The pin to reveal when returning from a paged shelf.
    var returning: UUID?
    /// Updates the return destination when the shelf has moved.
    let locate: (CGRect) -> Void
    /// Changes the saved pins.
    let actions: ShelfActions
    /// Holds the pin that is turning into a cloud.
    let exit: ShelfExit
    /// Opens this window’s command bar from the clicked field and its local draft.
    var openSearch: ((CGRect, String) -> Void)?
    /// Hides the original field while the command bar is using its place.
    var searching = false
    /// Stable name for measuring an icon in content coordinates.
    static let coordinateSpace = "StartPage"

    @Environment(\.plumeTheme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.appearsActive) private var active
    @Environment(\.isEnabled) private var enabled
    @State private var draft = ""
    @State private var rejected = false
    @FocusState private var focus: StartFocus?

    /// The window’s actions, with a cloud before a pin goes away.
    private var farewells: ShelfActions {
        ShelfActions(
            move: actions.move,
            remove: { pin, center in
                exit.farewell = ShelfFarewell(pin: pin, center: center, start: .now)
                actions.remove(pin, center)
            }, edit: actions.edit)
    }

    var body: some View {
        let opaque = solid || theme.increased || !active
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                Text(verbatim: name)
                    .font(Theme.name)
                    .tracking(Theme.nameTracking)
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
                    .truncationMode(.tail)
                StartDate().font(Theme.date)
            }
            .padding(.bottom, Theme.searchGap)
            HStack(spacing: Theme.group) {
                Image(systemName: "magnifyingglass").accessibilityHidden(true)
                SearchField(
                    draft: $draft, send: { if intercept(draft) { draft = "" } else { rejected = !submit(draft) } },
                    down: {
                        guard !pins.isEmpty else { return false }
                        focus = .shelf
                        return true
                    },
                    cancel: {
                        if draft.isEmpty { focus = nil }
                        draft = ""
                    }
                )
                .focused($focus, equals: .search)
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
                if let openSearch {
                    GeometryReader { field in
                        Color.clear.contentShape(Capsule())
                            .onTapGesture { openSearch(field.frame(in: .global), draft) }
                            .accessibilityHidden(true)
                    }
                }
            }
            .overlay {
                Capsule().strokeBorder(
                    focus == .search ? theme.accent : theme.divider,
                    lineWidth: focus == .search ? Theme.hair : Theme.rule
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
            if pins.isEmpty {
                Label {
                    if privateWindow {
                        Text("Pins last until this window closes.")
                    } else {
                        Text("Pin a tab to keep it here.")
                    }
                } icon: {
                    Image(systemName: "pin")
                }
                .font(Theme.date)
                .frame(height: Theme.shelfArea)
            } else {
                PinShelf(
                    pins: pins, opaque: opaque, focus: $focus, select: select, returning: returning,
                    locate: locate, actions: farewells, tuning: tuning
                )
                .frame(height: Theme.shelfArea)
            }
        }
        .foregroundStyle(theme.ink)
        .padding(.bottom, Theme.gap)
        .frame(maxWidth: Theme.column)
        .padding(.horizontal, Theme.outer)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if opaque {
                theme.surface
            } else {
                StartContrast()
            }
        }
        .overlay {
            if let farewell = exit.farewell {
                PuffView(farewell: farewell, tuning: tuning) {
                    if exit.farewell?.id == farewell.id { exit.farewell = nil }
                }
                .id(farewell.id)
            }
        }
        .coordinateSpace(.named(Self.coordinateSpace))
        .onChange(of: enabled ? focusRequest : nil, initial: true) {
            focus = enabled ? .search : nil
        }
    }
}
