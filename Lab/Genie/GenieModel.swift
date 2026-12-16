import Observation
import OSLog
import SwiftUI
import WebKit

/// Step 1.2: opens a page out of an icon and sends it back, with a picture of the page standing in for it while it moves.
///
/// The sheet never shows the web view itself, because SwiftUI's effects can't draw a view made by AppKit. The live page waits under the
/// sheet, invisible but painted, and takes over once the sheet has arrived.
@Observable
final class GenieModel: NSObject {
    /// What is on the screen.
    enum Phase {
        /// The start page.
        case start
        /// The sheet flies out of the icon, or is held at one moment.
        case opening
        /// The sheet has arrived and the page isn't ready.
        case waiting
        /// The page takes over from the sheet.
        case revealing
        /// The page.
        case open
        /// The page, while its picture is taken before it goes back.
        case leaving
        /// The sheet flies back into the icon.
        case closing
    }

    /// A picture of a page, as it looked when the owner left it.
    ///
    /// It can show something private, so it's only ever in memory, and only the newest one is kept.
    struct Picture: Equatable {
        /// The site it shows.
        let site: GenieSite
        /// The picture itself, with every pixel of the display.
        let image: CGImage
        /// The size of the page, in points.
        let size: CGSize
        /// Whether the page was dark.
        let isDark: Bool
    }

    /// The longest the sheet stays after arriving, whatever the page does, in seconds.
    static let patience = 3.0

    /// The longest that going back waits for the page's picture, in seconds.
    ///
    /// A page that hangs may never give one. Then the sheet leaves without it, so Back always answers.
    static let pictureLimit = 0.25

    /// How long a new sheet stands still before it moves, in seconds.
    ///
    /// Its first frame is the expensive one: a layer as large as the page, and the picture copied into it. Three frames later it's ready, so no
    /// frame is late while something moves.
    static let preparation = 3.0 / 60

    /// The numbers the owner tunes by hand.
    var tuning = GenieTuning()
    /// Whether nothing should travel, to try Reduce Motion without changing the Mac.
    var isCalm = false {
        didSet {
            guard isCalm, !oldValue else { return }
            switch phase {
            case .opening where isMoving:
                capturing?.cancel()
                flight = nil
                sheetOpacity = 1
                wait()
            case .closing where flight != nil, .leaving:
                fadeOut()
            case .waiting where flight != nil:
                flight = nil
                sheetOpacity = 1
            case .revealing where flight != nil:
                flight = nil
                sheetOpacity = 1
                pageOpacity = 1
                settle(transition)
            default: break
            }
        }
    }
    /// Whether pages take two seconds to load, to see a site without a picture.
    var isSlow = false
    /// The size of the place for the page.
    var size = CGSize.zero

    /// What is on the screen.
    private(set) var phase = Phase.start {
        didSet { signposter.emitEvent("Phase", "\(String(describing: self.phase), privacy: .public)") }
    }
    /// The site whose page is open, opening or closing.
    private(set) var site: GenieSite? {
        didSet { if let site, let index = GenieSite.all.firstIndex(of: site) { magnified = index } }
    }
    /// The icon that is drawn magnified, as in the approved pictures: the one of the last site that opened.
    ///
    /// It follows the site, so the sheet can't come out of somebody else's icon.
    private(set) var magnified = 3
    /// The sheet's trip, or `nil` when there is no sheet.
    private(set) var flight: GenieFlight?
    /// The newest picture of a page.
    private(set) var picture: Picture?
    /// How visible the sheet is.
    ///
    /// It only changes when the page takes over.
    private(set) var sheetOpacity = 1.0
    /// How visible the page is.
    private(set) var pageOpacity = 0.0
    /// Whether the page has loaded and is painted.
    private(set) var isReady = false
    /// What happened, for the panel: how long the last picture took, or what went wrong.
    private(set) var note = " "

    /// The page.
    let webView: WKWebView

    /// Marks each phase in Instruments, so a late frame can be matched to what was going on.
    @ObservationIgnored private let signposter = OSSignposter(subsystem: "Lab", category: .pointsOfInterest)
    @ObservationIgnored private var pending: Task<Void, any Error>?
    @ObservationIgnored private var capturing: Task<Void, Never>?
    @ObservationIgnored private var loading: Task<Void, any Error>?
    @ObservationIgnored private var painting: Task<Void, Never>?
    @ObservationIgnored private var loadedSite: GenieSite?
    /// The load that makes the page ready.
    @ObservationIgnored private var navigation: WKNavigation?
    @ObservationIgnored private var isLate = false
    /// Counts animation and phase transitions so stale `withAnimation` completions are ignored.
    @ObservationIgnored private var transition = 0

    /// Creates the page, without scripts and without a place on disk.
    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        webView.navigationDelegate = self
    }

    /// The picture to fly with, or `nil` when the site has none that fits.
    var sheetPicture: CGImage? {
        guard let picture, picture.site == site, picture.size == size, picture.isDark == isDark else { return nil }
        return picture.image
    }

    /// Whether the sheet is moving right now.
    ///
    /// Nothing is redrawn when it isn't.
    var isMoving: Bool {
        (phase == .opening || phase == .closing) && (flight?.length ?? 0) > 0
    }

    /// The held moment shown by the slider, or `0` when no moment is held.
    var heldMoment: Double {
        get {
            guard phase == .opening, let flight, flight.length == 0 else { return 0 }
            return flight.from
        }
        set { hold(at: newValue, GenieSite.all[magnified]) }
    }

    /// Opens a site out of its icon.
    ///
    /// If the same site is on its way back, it turns around.
    func open(_ site: GenieSite) {
        switch phase {
        case .start: break
        case .closing where !isCalm && site == self.site && flight != nil:
            return fly(from: resting, to: arrival, as: .opening)
        case .closing: break
        case .opening, .waiting, .revealing, .open, .leaving: return
        }
        self.site = site
        load(site, force: isSlow)
        if isCalm {
            capturing?.cancel()
            flight = nil
            sheetOpacity = 1
            wait()
        } else {
            fly(from: 0, to: arrival, as: .opening)
        }
    }

    /// Goes back to the start page.
    ///
    /// A sheet on its way out turns around at once. An open page is photographed first, for at most ``pictureLimit``.
    func close() {
        switch phase {
        case .start, .leaving, .closing: return
        case .opening: return isCalm ? fadeOut() : fly(from: resting, to: 0, as: .closing)
        case .waiting, .revealing: return isCalm || flight == nil ? fadeOut() : fly(from: 1, to: 0, as: .closing)
        case .open: break
        }
        if isCalm { return fadeOut() }
        guard let site else { return }
        phase = .leaving
        capturing?.cancel()
        capturing = Task { leave(with: await photograph(site)) }
        pending?.cancel()
        pending = Task {
            try await Task.sleep(for: .seconds(Self.pictureLimit))
            leave(with: nil)
        }
    }

    /// Sends the sheet back, with the picture or without one.
    ///
    /// Whichever comes second is too late and changes nothing.
    private func leave(with picture: Picture?) {
        guard phase == .leaving else { return }
        capturing?.cancel()
        capturing = nil
        self.picture = picture
        fly(from: 1, to: 0, as: .closing)
    }

    /// Stops the sheet at one moment, so it can be looked at.
    ///
    /// Passing `0` returns to the start page. Opening or going back continues from any later moment.
    func hold(at progress: Double, _ site: GenieSite) {
        guard phase != .open, phase != .revealing, phase != .leaving else { return }
        transition &+= 1
        pending?.cancel()
        capturing?.cancel()
        if progress <= 0 {
            (pageOpacity, sheetOpacity) = (0, 1)
            finish()
            return
        }
        self.site = site
        (phase, pageOpacity, sheetOpacity) = (.opening, 0, 1)
        flight = GenieFlight(from: progress, to: progress, start: .now, seconds: tuning.seconds)
    }

    /// Lets a held sheet continue.
    func letGo() {
        guard phase == .opening, let flight, flight.length == 0, let site else { return }
        load(site, force: isSlow)
        if isCalm {
            self.flight = nil
            sheetOpacity = 1
            wait()
        } else {
            fly(from: flight.from, to: arrival, as: .opening)
        }
    }

    /// Forgets the picture, so the next site opens without one.
    func forget() { picture = nil }

    /// Cancels all pending tasks when the experiment view disappears.
    func stop() {
        transition &+= 1
        pending?.cancel()
        capturing?.cancel()
        loading?.cancel()
        painting?.cancel()
        (pending, capturing, loading, painting) = (nil, nil, nil, nil)
    }

    /// Gets everything ready before the first flight: the shader, a page and its picture.
    ///
    /// It gives way as soon as a site is opened.
    func prepare(_ site: GenieSite) async {
        do {
            try await GenieSheet.shader(.resting, size: size, tuning: tuning, scale: 2).compile(as: .layerEffect)
        } catch {
            note = "the shader doesn't compile: \(error)"
        }
        guard phase == .start else { return }
        load(site)
        for await isReady in Observations({ self.isReady }) where isReady { break }
        guard phase == .start, let picture = await photograph(site), phase == .start else { return }
        self.picture = picture
    }

    // MARK: The flight

    private var isDark: Bool { webView.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
    private var arrival: Double { 1 + tuning.settling / (tuning.milliseconds / 1000) }
    /// The progress at which a sheet without a bounce looks exactly as this one does now.
    private var resting: Double { tuning.resting(flight?.progress(at: .now) ?? 1) }

    private func fly(from: Double, to: Double, as phase: Phase) {
        transition &+= 1
        pending?.cancel()
        capturing?.cancel()
        let rest = flight == nil ? Self.preparation : 0
        let flight = GenieFlight(from: from, to: to, start: .now + rest, seconds: tuning.seconds)
        (self.flight, self.phase, sheetOpacity) = (flight, phase, 1)
        // The page hides behind the sheet, so it can only go once the sheet has been drawn.
        if rest == 0 { pageOpacity = 0 }
        pending = Task {
            try await Task.sleep(for: .seconds(rest / 2))
            pageOpacity = 0
            try await Task.sleep(for: .seconds(rest / 2 + flight.length))
            if phase == .opening { wait() } else { finish() }
        }
    }

    private func wait() {
        transition &+= 1
        pending?.cancel()
        (phase, isLate) = (.waiting, false)
        reveal()
        guard phase == .waiting else { return }
        pending = Task {
            try await Task.sleep(for: .seconds(Self.patience))
            isLate = true
            reveal()
        }
    }

    private func reveal() {
        guard phase == .waiting, isReady || isLate else { return }
        transition &+= 1
        let token = transition
        pending?.cancel()
        phase = .revealing
        if flight == nil {
            withAnimation(.easeOut(duration: 0.2)) {
                pageOpacity = 1
            } completion: {
                self.settle(token)
            }
        } else {
            pageOpacity = 1
            withAnimation(.easeOut(duration: 0.12)) {
                sheetOpacity = 0
            } completion: {
                self.settle(token)
            }
        }
    }

    private func settle(_ token: Int) {
        guard phase == .revealing, token == transition else { return }
        (flight, sheetOpacity, phase) = (nil, 1, .open)
    }

    private func fadeOut() {
        transition &+= 1
        let token = transition
        pending?.cancel()
        capturing?.cancel()
        flight = nil
        sheetOpacity = 1
        phase = .closing
        withAnimation(.easeOut(duration: 0.2)) {
            pageOpacity = 0
        } completion: {
            if self.phase == .closing, self.flight == nil, token == self.transition { self.finish() }
        }
    }

    private func finish() {
        transition &+= 1
        (flight, site, phase) = (nil, nil, .start)
    }

    // MARK: The page

    private func load(_ site: GenieSite, force: Bool = false) {
        guard force || loadedSite != site else { return }
        (loadedSite, isReady) = (site, false)
        loading?.cancel()
        painting?.cancel()
        // Away with the last site first. If this one never finishes, the sheet uncovers an empty page and not somebody else's.
        navigation = nil
        webView.loadHTMLString("<!doctype html><meta name=\"color-scheme\" content=\"light dark\">", baseURL: nil)
        loading = Task {
            if isSlow { try await Task.sleep(for: .seconds(2)) }
            try Task.checkCancellation()
            navigation = webView.loadHTMLString(site.page, baseURL: nil)
        }
    }

    /// Takes a picture of a site's page.
    ///
    /// - Returns: The picture, or `nil` when the page is unfinished, WebKit gives none, or another site was loaded meanwhile.
    private func photograph(_ site: GenieSite) async -> Picture? {
        guard isReady, loadedSite == site, size.width > 0 else { return nil }
        let size = size
        let start = ContinuousClock.now
        let interval = signposter.beginInterval("Picture")
        defer { signposter.endInterval("Picture", interval) }
        do {
            let image = try await webView.takeSnapshot(configuration: nil)
            // Marked unsafe for the rectangle's pointer, which isn't used.
            guard let pixels = unsafe image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                return nil
            }
            guard !Task.isCancelled, loadedSite == site else { return nil }
            let milliseconds = (ContinuousClock.now - start) / .milliseconds(1)
            note =
                "Picture: \(pixels.width) by \(pixels.height), \(milliseconds.formatted(.number.precision(.fractionLength(1)))) ms"
            return Picture(site: site, image: pixels, size: size, isDark: isDark)
        } catch {
            guard !Task.isCancelled else { return nil }
            note = "No picture: \(error.localizedDescription)"
            return nil
        }
    }
}

extension GenieModel: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation?) {
        guard let navigation, navigation === self.navigation else { return }
        painting?.cancel()
        painting = Task {
            // A tiny picture is only ready once the page has been painted, so the sheet never uncovers an empty page.
            let configuration = WKSnapshotConfiguration()
            configuration.snapshotWidth = 32
            _ = try? await webView.takeSnapshot(configuration: configuration)
            guard !Task.isCancelled, navigation === self.navigation else { return }
            isReady = true
            reveal()
        }
    }
}
