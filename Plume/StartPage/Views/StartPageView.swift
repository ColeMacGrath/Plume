import SwiftUI

/// The time, a search field and the current window's pins, on the Mac and in the Mac style of an iPad.
///
/// The search field and the background differ between the two, so the window supplies both.
struct StartPageView<Search: View, Backdrop: View>: View {
    /// The current space's name while nothing else on screen shows it.
    let name: String?
    /// Whether pins disappear when this window closes.
    var privateWindow = false
    /// The ordered pins in this window.
    let pins: [ShelfPin]
    /// A request from the address shortcut or the sidebar.
    let focusRequest: Int
    /// The part that listens to the keyboard first.
    var start = StartFocus.search
    /// The window-independent sizing preferences for the shelf.
    var tuning = ShelfTuning.compact
    /// Selects an existing pin by identity.
    let select: (ShelfPin, CGRect) -> Void
    /// The pin to reveal when returning from a paged shelf.
    var returning: UUID?
    /// Updates the return destination when the shelf has moved.
    var locate: (CGRect) -> Void = { _ in }
    /// Changes the saved pins.
    let actions: ShelfActions
    /// Holds the pin that is turning into a cloud.
    let exit: ShelfExit
    /// Goes from the shelf to the search field where that isn’t a matter of focus.
    var openSearch: (() -> Void)?
    /// The search field, which shares the keyboard with the shelf.
    @ViewBuilder let search: (FocusState<StartFocus?>.Binding) -> Search
    /// What lies behind everything while the window needs no solid surface.
    @ViewBuilder let backdrop: Backdrop

    @Environment(\.plumeTheme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.appearsActive) private var active
    @Environment(\.isEnabled) private var enabled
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
            StartClock()
                // In the gap, so the clock and the search field stay where they are when the sidebar opens.
                .overlay(alignment: .bottom) {
                    if let name { StartName(name: name).offset(y: Theme.searchGap - Theme.group) }
                }
                .padding(.bottom, Theme.searchGap)
            search($focus)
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
                    locate: locate, actions: farewells, tuning: tuning, waitsForKeys: start == .shelf,
                    leave: openSearch ?? { focus = .search }
                )
                .frame(height: Theme.shelfArea)
            }
        }
        .foregroundStyle(theme.ink)
        .background { if !opaque { StartShade() } }
        .padding(.bottom, Theme.gap)
        .frame(maxWidth: Theme.column)
        .padding(.horizontal, Theme.outer)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { if opaque { theme.surface } else { backdrop } }
        .overlay {
            if let farewell = exit.farewell {
                PuffView(farewell: farewell, tuning: tuning) {
                    if exit.farewell?.id == farewell.id { exit.farewell = nil }
                }
                .id(farewell.id)
            }
        }
        .coordinateSpace(.named(PinShelf.page))
        .onChange(of: enabled ? focusRequest : nil, initial: true) {
            focus = enabled ? start : nil
        }
    }
}
