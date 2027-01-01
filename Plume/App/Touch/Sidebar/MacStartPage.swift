import SwiftUI

/// The start page of Plume for Mac with the parts that differ on iPad.
struct MacStartPage: View {
    /// The window.
    let stage: Stage
    /// The tab, if one is open.
    let tab: TouchTab?
    @State private var exit = ShelfExit()
    @State private var request = 0

    var body: some View {
        let space = stage.browser.space
        StartPageView(
            name: space.isPrivate || !stage.isSidebarShown ? space.name : nil, privateWindow: space.isPrivate,
            pins: stage.pins, focusRequest: request, start: .shelf, tuning: stage.settings.shelfTuning,
            select: open, actions: actions, exit: exit, openSearch: { stage.open(.search) }
        ) { _ in
            MacStartSearch(stage: stage, isCurrent: tab === stage.browser.tab)
        } backdrop: {
            SpaceMesh(color: space.color)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        // Typing begins a search, as it does in the field on the Mac.
        .onKeyPress(characters: .alphanumerics, phases: .down) { key in
            guard stage.card == nil || stage.card == .search,
                key.modifiers.isDisjoint(with: [.command, .control, .option])
            else { return .ignored }
            // More letters can arrive before the field has the keyboard.
            stage.typed += key.characters
            if stage.card == nil { stage.open(.search) }
            return .handled
        }
        // The keyboard comes back to the sites when a card closes.
        .onChange(of: stage.card == nil) { _, isClosed in if isClosed { request += 1 } }
    }

    private var actions: ShelfActions {
        ShelfActions(
            move: { pin, next in stage.browser.tabs.move(pin, before: next, pinned: true) },
            remove: { pin, _ in
                stage.thuds += 1
                stage.browser.tabs.togglePin(pin.id)
            }, edit: { stage.open(.pin($0)) })
    }

    /// Opens a site from its place on this page.
    private func open(_ pin: ShelfPin, from icon: CGRect) {
        let page = tab.map(stage.pane(of:)) ?? stage.pageArea
        if let tab, tab !== stage.browser.tab { stage.focus(tab) }
        stage.openPin(pin, from: CGPoint(x: page.minX + icon.midX, y: page.minY + icon.midY))
    }
}

#if DEBUG
    #Preview {
        TouchPreview(sites: [], pins: 12) { MacStartPage(stage: $0, tab: $0.browser.tab) }
    }
#endif
