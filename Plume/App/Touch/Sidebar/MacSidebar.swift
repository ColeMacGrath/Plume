import SwiftUI

/// The sidebar of Plume for Mac, with rows tall enough for a finger.
struct MacSidebar: View {
    /// The window.
    let stage: Stage
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let browser = stage.browser, space = browser.space, window = stage.window, width = Stage.sidebarWidth,
            isShown = stage.isSidebarShown
        let listings = browser.root.directory.listings
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                header
                MacAddress(stage: stage)
            }
            .padding(.horizontal, Theme.inset)
            .dynamicTypeSize(...BarView.largest)
            SpaceScroll(isEnabled: !space.isPrivate && listings.count > 1, advance: stage.advanceSpace) {
                TabsView(
                    host: stage, privateWindow: space.isPrivate, spaceName: space.name,
                    manageSpaces: { stage.sheet = .spaces }, showPrivate: showPrivate,
                    canBrowse: isShown && stage.commandTarget != nil, browseRequest: stage.tabFocusRequest,
                    newTab: { stage.newSearch(from: foot) },
                    showStartPage: browser.tab.isBlank ? nil : { stage.newTab(from: foot) },
                    spaces: listings, selectedSpace: space.isPrivate ? nil : space.id, chooseSpace: choose
                ) {
                    Button("Settings", systemImage: "gearshape") { stage.sheet = .settings }
                        .labelStyle(.iconOnly)
                        .buttonStyle(QuietButtonStyle())
                        .help("Settings")
                }
            }
        }
        .padding(.top, max(window.insets.top, 10))
        .padding(.bottom, max(window.insets.bottom - Theme.inset, 0))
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

    /// The page beside the last line, where its buttons open one.
    private var foot: CGPoint { CGPoint(x: stage.pageArea.minX, y: stage.window.size.height - 40) }

    private func show(_ space: TouchSpace) {
        stage.show(space, from: CGPoint(x: stage.pageArea.minX, y: 170))
    }

    private func choose(_ id: UUID) {
        if let space = stage.browser.spaces.first(where: { $0.id == id }) { show(space) }
    }

    private func showPrivate() {
        if let space = stage.browser.spaces.last, space.isPrivate { show(space) }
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
}

#if DEBUG
    #Preview("Two tabs") {
        TouchPreview { MacSidebar(stage: $0) }
    }
    #Preview("Many pins") {
        TouchPreview(pins: 80) { MacSidebar(stage: $0) }
    }
#endif
