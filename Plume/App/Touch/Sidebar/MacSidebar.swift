import SwiftUI

/// The sidebar of Plume for Mac, with rows tall enough for a finger.
struct MacSidebar: View {
    /// The window.
    let stage: Stage
    @Environment(\.colorScheme) private var scheme

    @FocusState private var browsing: Bool
    @State private var position = ScrollPosition(idType: UUID.self)
    @State private var pinPosition = ScrollPosition(idType: UUID.self)
    /// How tall all the pins are together, once they are on screen.
    @State private var pinHeight: CGFloat?

    var body: some View {
        let space = stage.browser.space, window = stage.window, width = Stage.sidebarWidth,
            isShown = stage.isSidebarShown
        let tabs = stage.browser.tabs
        let pins = tabs.session.tabs.prefix(while: \.pinned).map { stage.browser.handle($0.id) }
        // The house button leads to the start page, so it has no row, as on the Mac.
        let others = stage.browser.list.filter { !$0.isPinned && !$0.isBlank }
        VStack(spacing: 8) {
            header
            MacAddress(stage: stage)
            SpaceMenu(stage: stage)
            if !pins.isEmpty {
                shelf(pins)
            }
            Divider().padding(.horizontal, 8)
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(others) { MacRow(tab: $0, stage: stage) }
                }
                .scrollTargetLayout()
            }
            .scrollPosition($position)
            .scrollBounceBehavior(.basedOnSize)
            .focusable(isShown && stage.card == nil)
            .focused($browsing)
            .onChange(of: stage.tabFocusRequest) {
                browsing = true
                showSelection()
            }
            .onKeyPress(keys: [.upArrow, .downArrow, .escape]) { press in
                guard browsing, press.modifiers.isDisjoint(with: [.command, .control, .option, .shift]),
                    stage.commandTarget != nil
                else { return .ignored }
                if press.key == .escape {
                    browsing = false
                } else {
                    tabs.advance(by: press.key == .upArrow ? -1 : 1)
                    showSelection()
                }
                return .handled
            }
            footer
        }
        .padding(.horizontal, 10)
        .padding(.top, max(window.insets.top, 10))
        .padding(.bottom, max(window.insets.bottom, 10))
        .frame(width: width, height: window.size.height)
        .background {
            Rectangle()
                .fill(.clear)
                .glassEffect(.regular.tint(stage.readableTint(scheme)), in: .rect)
                .background {
                    SpaceBackdrop(color: space.color)
                }
        }
        .overlay(alignment: .trailing) { Rectangle().fill(.separator).frame(width: 1) }
        .position(x: isShown ? width / 2 : -width / 2 - 8, y: window.size.height / 2)
        .accessibilityHidden(!isShown || stage.card != nil)
    }

    /// The pins, which scroll by themselves when they would push the tabs and the buttons out of the window.
    private func shelf(_ pins: [TouchTab]) -> some View {
        let rows = CGFloat((pins.count + 3) / 4), gap: CGFloat = 7
        let whole = pinHeight ?? rows * (Theme.tile + gap) - gap
        return ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: gap), count: 4), spacing: gap) {
                ForEach(pins) { MacPin(tab: $0, stage: stage) }
            }
            .scrollTargetLayout()
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { pinHeight = $0 }
        }
        .scrollPosition($pinPosition)
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(whole, max(stage.window.size.height * 0.35, 2 * Theme.tile + gap)))
    }

    /// Brings the current tab into view, on the shelf or in the list.
    private func showSelection() {
        guard let id = stage.browser.tabs.session.selection else { return }
        if stage.browser.tab.isPinned { pinPosition.scrollTo(id: id) } else { position.scrollTo(id: id) }
    }

    private var header: some View {
        HStack(spacing: 0) {
            MacButton("Hide sidebar", symbol: "sidebar.left") {
                stage.animate(Feel.page) { stage.isSidebarShown = false }
            }
            Spacer()
            PlacedButton(stage: stage) {
                stage.goBack(from: $0)
            } label: {
                MacSymbol(symbol: "arrow.backward")
            }
            .disabled(!stage.browser.tab.canGoBack)
            .accessibilityLabel("Back")
            PlacedButton(stage: stage) {
                stage.goForward(from: $0)
            } label: {
                MacSymbol(symbol: "arrow.forward")
            }
            .disabled(!stage.browser.tab.canGoForward)
            .accessibilityLabel("Forward")
        }
        // A window that doesn't fill the screen has its own buttons in this corner.
        // Off screen it needs no room, and the system would push the row back into the window to make some.
        .containerCornerOffset(stage.isSidebarShown ? .leading : [], sizeToFit: true)
    }

    private var footer: some View {
        HStack(spacing: 0) {
            PlacedButton(stage: stage) {
                stage.newSearch(from: $0)
            } label: {
                Label("New tab", systemImage: "plus").font(.subheadline).padding(.horizontal, 10).frame(
                    maxWidth: .infinity, minHeight: 44, alignment: .leading
                ).contentShape(.rect)
            }
            PlacedButton(stage: stage) {
                stage.newTab(from: $0)
            } label: {
                MacSymbol(symbol: "house")
            }
            .disabled(stage.browser.tab.isBlank)
            .accessibilityLabel("Show Start Page")
            MacButton("Settings", symbol: "gearshape") { stage.sheet = .settings }
        }
    }
}

#if DEBUG
    #Preview("Two tabs") {
        TouchPreview { MacSidebar(stage: $0) }
    }
    #Preview("Many pins") {
        TouchPreview(pins: 80) { MacSidebar(stage: $0) }
    }
#endif
