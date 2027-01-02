// plume-allow: only UIDevice tells an iPad, whose windows have buttons in the corner.
import SwiftUI

/// The whole screen: pages at the back, all tabs, then the glass.
struct StageView: View {
    /// The name of the window’s coordinates.
    nonisolated static let space = "stage"
    /// The window’s state.
    let stage: Stage
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(SplitGap.key) private var hidesGap = false

    var body: some View {
        GeometryReader { outer in
            let area = stage.pageArea
            // An open card or question comes first.
            let swipes = !stage.isGridShown && !stage.isMac && stage.card == nil && !stage.isStripOpen
            ZStack {
                if stage.isGridShown { GridView(stage: stage) }
                PagesView(stage: stage)
                    .position(x: area.midX, y: area.midY)
                if stage.isMac { MacSidebar(stage: stage).transition(.move(edge: .leading)) }
                Scrim(stage: stage)
                SplitGuides(stage: stage)
                GestureDrops(stage: stage)
                if stage.isMac {
                    MacOverlay(stage: stage)
                    CarryDrop(stage: stage)
                    if stage.lifted != nil { LiftTarget(stage: stage) }
                } else {
                    BarView(stage: stage).transition(.opacity)
                }
                CallNotice(stage: stage)
                PageNotice(stage: stage)
                DownloadDrop(stage: stage)
            }
            .frame(width: stage.window.size.width, height: stage.window.size.height)
            // On an iPhone Duo the page ends before the side of the screen, where a swipe begins.
            .contentShape(.rect)
            .gesture(EdgeSwipe(stage: stage, isForward: false, isEnabled: swipes))
            .gesture(EdgeSwipe(stage: stage, isForward: true, isEnabled: swipes))
            .overlayPreferenceValue(TabHover.Target.self) { row in
                let shows = stage.isMac && stage.isSidebarShown && stage.card == nil && stage.carry == nil
                if shows, !stage.browser.space.isPrivate {
                    TabHover(model: stage.tabs, target: row, edge: Stage.sidebarWidth, close: stage.closeRow)
                }
            }
            .coordinateSpace(.named(Self.space))
            .onGeometryChange(for: CGSize.self) {
                $0.containerCornerInsets.topLeading
            } action: { corner in
                // Only iPad has windows with buttons in this corner.
                if UIDevice.current.userInterfaceIdiom == .pad { stage.windowControls = corner }
            }
            .ignoresSafeArea()
            .onChange(of: outer.safeAreaInsets.bottom, initial: true) { _, bottom in
                // Only a keyboard is this tall.
                stage.animate(Feel.drop) { stage.keyboard = bottom > 120 ? bottom : 0 }
            }
        }
        .background { WindowReader(stage: stage).ignoresSafeArea(.keyboard) }
        .onChange(of: reduceMotion, initial: true) { stage.reduceMotion = reduceMotion }
        .onChange(of: hidesGap) { stage.animate(Feel.page) { stage.wantsNoGap = hidesGap } }
        // Another window can rename the space or give it another color.
        .onChange(of: stage.browser.root.directory.listings) { stage.browser.refresh() }
        // Private browsing looks different from everything else, down to the status bar.
        .preferredColorScheme(scheme)
        .persistentSystemOverlays(stage.isBarHidden ? .hidden : .automatic)
    }

    private var scheme: ColorScheme? {
        if stage.browser.space.isPrivate { return .dark }
        #if DEBUG
            // A test opens Plume light or dark: -uitest-appearance <light or dark>.
            switch UserDefaults.standard.string(forKey: "uitest-appearance") {
            case "light": return .light
            case "dark": return .dark
            default: break
            }
        #endif
        return nil
    }
}

nonisolated extension BarGeometry {
    /// The whole window, from a view that stays inside the safe area.
    init(window proxy: GeometryProxy) {
        self.init()
        let insets = proxy.safeAreaInsets
        self.insets = insets
        size = CGSize(
            width: proxy.size.width + insets.leading + insets.trailing,
            height: proxy.size.height + insets.top + insets.bottom)
    }
}

#if DEBUG
    #Preview("Start page") {
        TouchPreview(sites: [], pins: 6) { StageView(stage: $0) }
    }
    #Preview("Private") {
        TouchPreview(sites: [], isPrivate: true) { StageView(stage: $0) }
    }
#endif
