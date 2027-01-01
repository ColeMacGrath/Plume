// plume-allow: the system’s own copy of a page is a UIView. SnapshotView shows it.
import SwiftUI

/// Everything the finger can change: the bar, its strips, the drops and the cards.
///
/// Values that change with every frame of a movement stand apart from the ones that change once in a while.
/// Only small views read the first kind, so a moving finger never redraws a page or the whole bar.
@Observable final class Stage {
    /// The spaces and tabs of this window.
    let browser: TouchBrowser
    /// The app’s settings.
    let settings: SettingsModel
    /// The finger on the pinned sites of the start page.
    let shelf = TouchShelf()

    /// Creates the stage of one window.
    ///
    /// - Parameters:
    ///   - browser: The spaces and tabs.
    ///   - settings: The app’s settings.
    init(_ browser: TouchBrowser, settings: SettingsModel) {
        self.browser = browser
        self.settings = settings
        browser.transition = { [weak self] change in
            guard let self else { return change() }
            self.change(from: lastTap, change)
        }
    }

    // MARK: The window

    /// Size, safe areas, side of the bar and fold.
    ///
    /// The view keeps it current.
    var window = BarGeometry()
    /// The room that iPad’s own window buttons take in the top corner, zero in full screen.
    var windowControls = CGSize.zero
    /// Height of the keyboard on screen.
    var keyboard: CGFloat = 0
    /// Width of the words on the main button.
    var labelWidth: CGFloat = 130
    /// Whether a person asked the system for less motion.
    var reduceMotion = false
    /// Whether the sidebar of the Mac style is on screen.
    var isSidebarShown = true
    /// Each request moves keyboard focus to the sidebar, even if it was hidden.
    var tabFocusRequest = 0
    /// Private tabs must remain inaccessible until the owner unlocks them.
    private(set) var privateLocked = false
    /// Whether the lock found no passcode to ask for and says so.
    private(set) var hasNoPasscode = false

    /// What the system answered when Plume asked who is there.
    enum Unlock { case confirmed, noPasscode, refused }

    /// Covers private browsing and puts away what was open over it.
    ///
    /// A half-typed address belongs to the private session. It must not wait there for the next space.
    func lockPrivate() {
        privateLocked = true
        hasNoPasscode = false
        guard browser.space.isPrivate else { return }
        isClosingAll = false
        finishReveal()
        sheet = nil
        game = nil
        toast = nil
        if card != .question { card = nil }
        searchHeight = 0
    }

    /// Uncovers private browsing after a yes.
    ///
    /// Without a passcode the system has nobody to ask. The tabs then wait for a tap by someone who read why.
    ///
    /// - Parameters:
    ///   - result: The system’s answer.
    ///   - byHand: Whether a person tapped the button.
    func unlockPrivate(_ result: Unlock, byHand: Bool) {
        switch result {
        case .confirmed: endLock()
        case .noPasscode: if byHand, hasNoPasscode { endLock() } else { hasNoPasscode = true }
        case .refused: hasNoPasscode = false
        }
    }

    /// Lifts the lock once nothing private is left behind it.
    func endLock() {
        privateLocked = false
        hasNoPasscode = false
    }

    // MARK: The finger

    /// One finger on the bar, from down to up.
    struct Touch {
        /// What the finger does.
        enum Mode { case waiting, menu, slide, lift, carry, spent }
        /// The button it came down on.
        let control: BarControl
        /// Where it came down.
        let start: CGPoint
        /// Where it is.
        var last: CGPoint
        /// How fast it goes, in points per second.
        var velocity = CGSize.zero
        /// What it does now.
        var mode = Mode.waiting
        /// An item was under the finger at some point, so letting go elsewhere cancels.
        var chose = false
        /// Down on the site icon in the main button.
        var onIcon = false
        /// Began on the small address, where a tap only brings the bar back.
        var wasPill = false
        /// Moved away at some point.
        ///
        /// Coming back to where it began still counts.
        var hasMoved = false
        /// Reached the strip, so the line of the buttons is the way back.
        var wentOut = false
        /// Pulled back against the pop.
        ///
        /// The strip is in its button, and letting go does nothing.
        var isBack = false
    }

    /// The finger itself.
    ///
    /// It moves with every frame, so nothing on screen observes it.
    @ObservationIgnored var touch: Touch? {
        didSet {
            if pressed != touch?.control { pressed = touch?.control }
            if mode != touch?.mode { mode = touch?.mode }
            // A button leans by less than a point for a step this small.
            let next =
                touch?.mode == .menu
                ? touch.map { CGPoint(x: ($0.last.x / 12).rounded() * 12, y: ($0.last.y / 12).rounded() * 12) } : nil
            if lean != next { lean = next }
        }
    }
    /// The button under the finger that came down.
    private(set) var pressed: BarControl?
    /// What the finger does.
    private(set) var mode: Touch.Mode?
    /// Roughly where the finger is, for the button that leans toward it.
    private(set) var lean: CGPoint?
    /// Waits for the end of the hold.
    @ObservationIgnored var holding: Task<Void, Never>?

    // MARK: The strip

    /// The actions beside a button.
    struct Strip {
        /// The button they came out of.
        let control: BarControl
        /// What can be chosen.
        var items: [StripItem]
        /// The color of the space it was opened in.
        ///
        /// Choosing another space changes the bar, and the item that was chosen keeps its color.
        let color: Color
        /// Stands over the end of the address without buttons, under the other thumb.
        var isFar = false
        /// Stays open after a hold without a choice, to be used with taps.
        var isSticky = false
        /// Whether it is on its way back into its button.
        var isClosing = false
        /// The button that the chosen item flies to.
        ///
        /// Without one, the item goes back in with the others.
        var landing: BarControl?

        /// The glass of an item that popped out.
        ///
        /// - Parameter item: The item.
        /// - Returns: Red for what closes something, otherwise the color of the space.
        func glass(of item: StripItem) -> Color { item.isDestructive ? .red : color }
    }

    /// The strip on screen, also while it closes.
    var strip: Strip?
    /// Whether the strip is out of its button.
    var isStripOpen = false
    /// The item under the finger.
    var hover: Int?
    /// Whether the finger dragged that item on, to what stands behind it.
    var isFurther = false
    /// The button under a finger that came from another one.
    var over: BarControl?
    /// Whether the clipboard probably holds a website.
    var hasCopiedSite = false
    /// Looks at the clipboard once.
    @ObservationIgnored var clipboardCheck: Task<Void, Never>?
    /// The drop that was let go.
    ///
    /// It flies back into the bar.
    var flying: Flight?

    /// A drop on its way home.
    struct Flight: Equatable {
        /// Tells one from the next.
        let id = UUID()
        /// Where it is.
        var frame: DropFrame
        /// Its picture, by its system name.
        let symbol: String
        /// The selected space's letter or emoji, in place of the fallback symbol.
        let letter: String?
        /// The color of the space.
        let color: Color
    }

    // MARK: The bar

    /// Whether the bar is the small address, while someone reads.
    var isBarHidden = false
    /// A short message in the main button.
    var toast: String?
    /// The height of the notice above the address, or zero without one.
    var noticeHeight: CGFloat = 0
    /// What the main button has grown into.
    var card: StageCard?
    /// The height that a card’s own content asked for.
    var cardHeight: CGFloat = 220
    /// The tabs that Close all tabs asks about.
    ///
    /// The answer counts for these only. A link can bring another space to the screen while the question waits.
    private(set) var closingAll: TabsModel?
    /// Whether Close all tabs waits for a yes.
    var isClosingAll: Bool {
        get { closingAll != nil && closingAll === browser.tabs }
        set { closingAll = newValue ? browser.tabs : nil }
    }
    /// A page of the app over everything, such as the history.
    var sheet: StageSheet?
    /// The feather game over everything, and whether it is kept.
    var game: GameMode?
    /// How far the page scrolled in one direction.
    @ObservationIgnored var scrollRun: CGFloat = 0
    /// The bar was brought back by hand, so a page that is still coasting doesn’t hide it again.
    @ObservationIgnored var keepsBar = false
    @ObservationIgnored var closing: Task<Void, Never>?

    // MARK: The page

    /// The height of what the search card lists.
    var searchHeight: CGFloat = 0
    /// Sideways travel while the main button is swiped.
    ///
    /// It changes with every frame.
    var slide: CGFloat = 0 {
        didSet {
            let next = slide == 0 ? 0 : slide < 0 ? -1 : 1
            if next != slideDirection { slideDirection = next }
        }
    }
    /// Which way the pages move: -1 to the next tab, 1 to the one before, 0 at rest.
    private(set) var slideDirection = 0
    /// The tabs on both sides, found once when the finger comes down.
    var beside: (before: TouchTab?, after: TouchTab?) = (nil, nil)
    /// Letting go now would change tabs.
    var isSlideArmed = false
    /// How far the page is pulled down.
    ///
    /// It changes with every frame.
    var pull: CGFloat = 0 {
        didSet {
            if isPulling != (pull > 0) { isPulling = pull > 0 }
            if isPullArmed != (pull > Feel.pullArmed) { isPullArmed = pull > Feel.pullArmed }
        }
    }
    /// Whether the page is pulled down at all.
    private(set) var isPulling = false
    /// Letting go now would do what the main button says.
    private(set) var isPullArmed = false
    /// What letting go of a pull would do.
    var pullChoice = PullChoice.reload
    /// Whether this finger may pull the page down.
    @ObservationIgnored var pullAllowed: Bool?
    /// The swipe from the side of the screen.
    var edge: EdgePull?
    /// The circle that opens into the next page.
    var reveal: Reveal?
    /// Waits for the next page before the circle opens.
    @ObservationIgnored var revealWait: Task<Void, Never>?
    /// How far the circle is open.
    var revealRadius: CGFloat = 0
    /// Where the page was last touched.
    ///
    /// Links open from there.
    @ObservationIgnored var lastTap = CGPoint.zero
    /// The height of each row of the sidebar on screen, so a page opens beside its row.
    @ObservationIgnored var rowHeights: [UUID: CGFloat] = [:]
    /// When that was, until the finger moves.
    @ObservationIgnored var tapped: ContinuousClock.Instant?

    // MARK: Two pages

    /// The tab on its way to one half.
    var carry: Carry?
    /// The tab that a person holds and carries out of the sidebar, while the system draws it under the finger.
    var lifted: TouchTab?
    /// The tab of the card that a person carries over the others in all tabs.
    var liftedCard: UUID?
    /// Whether a person wants both pages of a split to touch each other.
    ///
    /// Settings owns the choice.
    var wantsNoGap = UserDefaults.standard.bool(forKey: SplitGap.key)
    /// Whether both pages touch each other now.
    ///
    /// On a partly folded iPhone Duo the fold always stays clear between them.
    var hidesGap: Bool { wantsNoGap && window.fold == nil }
    /// The page that is going away.
    var leaving: Leaving?
    /// The half that letting go of the divider would close.
    var closingPane: PaneSide?
    /// The share of the first page when the drag began.
    @ObservationIgnored var dividerStart: CGFloat?

    // MARK: All tabs

    /// Where the page on screen stands: in the window, under the finger or in its card.
    enum Place: Equatable { case full, held, card }
    /// Where the page on screen stands now.
    var place = Place.full
    /// The page under the finger.
    ///
    /// It changes with every frame.
    var held = CGRect.zero
    /// Whether the cards of all tabs are open.
    var isGridOpen = false
    /// Whether the cards are on screen, also while they come and go.
    var isGridShown = false
    /// The page rests in its card, so the card shows its own picture.
    var isPageParked = false
    /// How far all tabs are scrolled.
    ///
    /// It changes with every frame, and only the page on its way to a card reads it.
    var gridScroll: CGFloat = 0
    /// The first line of cards worth drawing.
    var gridRow = 0
    /// When all tabs opened, for a double tap.
    @ObservationIgnored var gridOpened: ContinuousClock.Instant?

    // MARK: Haptics

    /// What someone typed on the start page before the field of the search card had the keyboard.
    var typed = ""
    /// Where the search field of the start page stands in the Mac style.
    @ObservationIgnored var startField: CGRect?

    /// Counts the light taps the person feels.
    var ticks = 0
    /// Counts the stronger taps the person feels.
    var thuds = 0

    /// Runs a change with its animation, or with a short fade for people who asked for less motion.
    ///
    /// - Parameters:
    ///   - animation: How it moves.
    ///   - change: The new state.
    ///   - done: Runs once everything stands still.
    func animate(_ animation: Animation, _ change: () -> Void, done: @escaping () -> Void = {}) {
        withAnimation(
            reduceMotion ? Feel.calm : animation, completionCriteria: .logicallyComplete, change, completion: done)
    }

    /// Waits for the next picture on screen, so a starting place is drawn before it moves.
    func nextFrame() async { try? await Task.sleep(for: .milliseconds(20)) }
}

/// What the main button grows into.
enum StageCard: Hashable { case search, site, more, question, layout, size, pin(UUID) }

/// Settings destinations that can also open directly from the iPad menu bar.
enum SettingsPage: Hashable {
    /// Space permissions or the rules for incoming links.
    case permissions, links
}

/// A page of the app that needs the whole screen.
enum StageSheet: Identifiable, Hashable {
    /// The pages.
    case downloads, history, bookmarks, archive, spaces, settings, setting(SettingsPage), share(URL)

    /// The page itself.
    var id: Self { self }
}

/// The three drops of a pull.
enum PullChoice: Int, CaseIterable {
    /// The choices from left to right.
    case close = -1, reload = 0, newTab = 1

    /// Its picture.
    var symbol: String {
        switch self {
        case .close: "xmark"
        case .reload: "arrow.clockwise"
        case .newTab: "plus"
        }
    }

    /// Its name on the main button.
    var title: String {
        switch self {
        case .close: String(localized: "Close tab")
        case .reload: String(localized: "Reload")
        case .newTab: String(localized: "New tab")
        }
    }
}

/// A swipe from the side of the screen, back from the left and forward from the right.
struct EdgePull: Equatable {
    /// Whether it goes to the next page, not to the one before.
    let isForward: Bool
    /// How far the finger is from the side.
    var travel: CGFloat
    /// The height of the finger.
    var y: CGFloat
    /// Whether there is a page to go to.
    let isPossible: Bool
    /// Letting go now changes the page.
    var isArmed: Bool { isPossible && travel > Feel.edgeArmed }
}

/// A circle opening into the next page.
struct Reveal {
    /// What the circle covers.
    enum Old {
        /// Another tab, still alive behind the circle.
        case tab(TouchTab)
        /// The system’s own copy of what a page showed, in the place where it stood.
        case picture(UIView, CGRect)
        /// The start page, in the place where it stood.
        case start(CGRect)
        /// All tabs stay behind the circle.
        case grid
        /// Only this tab opens, inside its half of a split.
        case pane(TouchTab)
    }

    /// Tells one from the next.
    let id = UUID()
    /// What the circle covers.
    let old: Old
    /// The middle of the circle.
    let center: CGPoint

    /// Whether something of the same tab stands behind the circle.
    var isCover: Bool {
        switch old {
        case .picture, .start: true;
        case .tab, .grid, .pane: false
        }
    }

    /// The tab that stays alive behind the circle.
    var oldTab: TouchTab? { if case .tab(let tab) = old { tab } else { nil } }

    /// Whether the circle opens this page of the tabs now on screen.
    ///
    /// - Parameter tab: A tab on screen.
    /// - Returns: False for the other half when only one arrives.
    func opens(_ tab: TouchTab) -> Bool {
        if case .pane(let only) = old { return only === tab }
        return true
    }
}
