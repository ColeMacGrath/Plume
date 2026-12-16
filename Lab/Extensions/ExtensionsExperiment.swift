import Observation
import WebKit

/// Step 1.1: loads Safari extensions from their installed apps, inside the sandbox, and measures what they do to a page.
///
/// Launch arguments choose what runs, so no address is written here: `-lab-address`, `-lab-extensions on|off`,
/// `-lab-runs`, and `-lab-video-from`, which plays the page's video from that second.
/// `-lab-settle` is how many seconds to wait after a page finished before looking at it, 1 if it's missing. The lists need about 3 seconds
/// after launch, so with less than 4 the first page can look unprotected although the extensions are on.
/// `-lab-protection YES` measures when blocking begins, and `-lab-fresh YES` gives the controller a new
/// identifier, so WebKit compiles the lists again.
/// `-lab-keep YES` keeps the website data, as a browser would, and `-lab-only` loads just the extension whose path has that word.
/// `-lab-started` is the moment the app was asked to open, in seconds since 1970, so protection is measured from there.
/// `-lab-memory YES` checks that what each extension saved at the last launch is still there, and saves something new.
/// `-lab-scheme default` runs the extensions at WebKit's own address instead of Safari's.
@Observable
final class ExtensionsExperiment: NSObject {
    /// Where the owner's two extensions are installed.
    private static let installed = [
        "/Applications/uBlock Origin Lite.app/Contents/PlugIns/uBlock Origin Lite Extension.appex",
        "/Applications/SponsorBlock.app/Contents/PlugIns/SponsorBlock Extension.appex",
    ]

    /// Whether an experiment already ran since launch.
    ///
    /// Two at once would spoil each other's data and numbers.
    private static var hasRun = false

    /// What happened so far, one line for each event.
    private(set) var log: [String] = []
    /// The page, once the experiment has started.
    private(set) var webView: WKWebView?

    @ObservationIgnored private var controller: WKWebExtensionController?
    @ObservationIgnored private var window: LabWindow?
    @ObservationIgnored private var contexts: [WKWebExtensionContext] = []
    @ObservationIgnored private var waiting: Waiting?

    /// The one page load the experiment waits for.
    private struct Waiting {
        let webView: WKWebView
        let navigation: WKNavigation
        let continuation: CheckedContinuation<Bool, Never>
    }

    /// Runs the whole experiment, as the launch arguments ask.
    ///
    /// Only the first call after launch does anything.
    func run() async {
        guard !Self.hasRun else { return note("an experiment already ran, so this window does nothing") }
        Self.hasRun = true
        let options = UserDefaults.standard
        let withExtensions = options.string(forKey: "lab-extensions") != "off"
        note("sandbox: \(ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] ?? "NONE")")

        let store = WKWebsiteDataStore(forIdentifier: Self.storeIdentifier)
        if !options.bool(forKey: "lab-keep") {
            await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        }
        let controller = makeController(store: store)
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store
        configuration.webExtensionController = controller
        configuration.mediaTypesRequiringUserActionForPlayback = []
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1200, height: 800), configuration: configuration)
        webView.navigationDelegate = self
        let window = LabWindow(tab: LabTab(webView: webView))
        (self.controller, self.window, self.webView) = (controller, window, webView)

        let heartbeat = options.bool(forKey: "lab-protection") ? Task { await Self.longestPause() } : nil
        defer { heartbeat?.cancel() }
        if withExtensions {
            let only = options.string(forKey: "lab-only")
            for path in Self.installed where only.map(path.contains) ?? true {
                await load(path, into: controller)
            }
        }
        controller.didOpenWindow(window)
        controller.didOpenTab(window.tab)
        controller.didFocusWindow(window)
        controller.didActivateTab(window.tab, previousActiveTab: nil)

        if options.bool(forKey: "lab-memory") {
            for context in contexts {
                await checkMemory(of: context)
            }
        }
        if let heartbeat {
            await waitForProtection(in: webView)
            heartbeat.cancel()
            note("longest pause of the main thread: \(await heartbeat.value)")
        }
        guard let text = options.string(forKey: "lab-address"), let address = URL(string: text) else {
            note("no -lab-address, so no page was opened")
            return
        }
        for run in 1...max(1, options.integer(forKey: "lab-runs")) {
            if !options.bool(forKey: "lab-keep") {
                await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
            }
            await measure(address, in: webView, run: run, settle: max(1, options.integer(forKey: "lab-settle")))
        }
        for context in contexts {
            note("\(context.webExtension.displayName ?? "?") errors: \(context.errors.map(\.localizedDescription))")
        }
        note("DONE")
    }

    /// A page that has nothing to block, for asking one question at a time.
    private static let harmlessPage = fixedAddress("https://example.com/")

    /// Returns an address written in this file, and stops right away if it was written wrong.
    private static func fixedAddress(_ text: StaticString) -> URL {
        guard let address = URL(string: "\(text)") else { preconditionFailure("\(text) isn't an address") }
        return address
    }

    /// The website data of this experiment, apart from everything else.
    ///
    /// Emptied before each page, unless `-lab-keep YES` keeps it.
    private static let storeIdentifier = UUID(uuid: (0x1A, 0xB0, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, 1))

    private func makeController(store: WKWebsiteDataStore) -> WKWebExtensionController {
        let configuration = WKWebExtensionController.Configuration(
            identifier: UserDefaults.standard.bool(forKey: "lab-fresh") ? UUID() : Self.storeIdentifier)
        configuration.defaultWebsiteDataStore = store
        let controller = WKWebExtensionController(configuration: configuration)
        controller.delegate = self
        return controller
    }

    /// Returns a new address for an extension to run at, in the form Safari uses.
    ///
    /// Extensions recognize their browser by this scheme. With WebKit's own `webkit-extension`, uBlock takes the app for
    /// Chrome and adds rules that make WebKit compile every list again at each launch. The host is new at every launch,
    /// because a page can read it from anything the extension adds to that page, and a lasting one would identify the owner.
    private static func safariAddress() throws -> URL {
        WKWebExtension.MatchPattern.registerCustomURLScheme("safari-web-extension")
        guard let address = URL(string: "safari-web-extension://\(UUID().uuidString.lowercased())/") else {
            throw URLError(.badURL)
        }
        return address
    }

    /// Loads one extension and grants exactly what its manifest requests, nothing optional.
    private func load(_ path: String, into controller: WKWebExtensionController) async {
        let clock = ContinuousClock()
        guard let bundle = Bundle(path: path) else {
            return note("\(path): the bundle can't be opened")
        }
        do {
            var start = clock.now
            let webExtension = try await WKWebExtension(appExtensionBundle: bundle)
            note("\(webExtension.displayName ?? "?") \(webExtension.version ?? "?"): created in \(clock.now - start)")
            note("  parse errors: \(webExtension.errors.map(\.localizedDescription))")
            let context = WKWebExtensionContext(for: webExtension)
            context.uniqueIdentifier = bundle.bundleIdentifier ?? path
            if UserDefaults.standard.string(forKey: "lab-scheme") != "default" {
                context.baseURL = try Self.safariAddress()
            }
            for permission in webExtension.requestedPermissions {
                context.setPermissionStatus(.grantedExplicitly, for: permission)
            }
            for pattern in webExtension.allRequestedMatchPatterns {
                context.setPermissionStatus(.grantedExplicitly, for: pattern)
            }
            note("  granted: \(webExtension.requestedPermissions.map(\.rawValue).sorted())")
            note("  sites: \(webExtension.allRequestedMatchPatterns.map(\.string).sorted())")
            note("  optional, not granted: \(webExtension.optionalPermissions.map(\.rawValue).sorted())")
            start = clock.now
            try controller.load(context)
            note("  loaded in \(clock.now - start)")
            start = clock.now
            try await context.loadBackgroundContent()
            note("  background ready in \(clock.now - start), blocks content: \(context.hasContentModificationRules)")
            // A changed file doesn't stop an extension from loading. It only shows up here.
            note("  errors after loading: \(context.errors.map(\.localizedDescription))")
            contexts.append(context)
        } catch {
            let problem = error as NSError
            note("\(path): FAILED \(problem.domain) \(problem.code) \(problem.localizedDescription)")
        }
    }

    /// Reads what the extension saved at the last launch, through its own options page, then saves something new.
    private func checkMemory(of context: WKWebExtensionContext) async {
        let name = context.webExtension.displayName ?? "?"
        guard let configuration = context.webViewConfiguration, let page = context.optionsPageURL else {
            return note("\(name): no options page, so its memory can't be read")
        }
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        guard await finished(webView.load(URLRequest(url: page)), in: webView) else {
            return note("\(name): its options page didn't open, so its memory can't be read")
        }
        do {
            let found = try await webView.callAsyncJavaScript(
                Self.memory, arguments: ["next": UUID().uuidString], contentWorld: .page)
            note("\(name) at \(context.baseURL.host() ?? "?"): \(found.map { "\($0)" } ?? "nothing")")
        } catch {
            note("\(name): memory couldn't be read: \(error.localizedDescription)")
        }
    }

    /// Asks for an address that uBlock blocks until it is really blocked, and writes down how long that took.
    ///
    /// Until then a page is open without protection, so this decides whether the first page has to wait.
    private func waitForProtection(in webView: WKWebView) async {
        let navigation = webView.loadSimulatedRequest(
            URLRequest(url: Self.harmlessPage), responseHTML: "<p>Waiting for protection</p>")
        guard await finished(navigation, in: webView) else {
            return note("the waiting page didn't open, so protection couldn't be measured")
        }
        let script = """
            const arrives = async (path) => {
                try { await fetch(path, { cache: "no-store" }); return true; } catch { return false; }
            };
            for (let tries = 1; tries <= 300; tries++) {
                if (!(await arrives("/adspop.js"))) { return (await arrives("/other.js")) ? tries : -1; }
                await new Promise(done => setTimeout(done, 5));
            }
            return 0;
            """
        do {
            let tries = try await webView.callAsyncJavaScript(script, contentWorld: .defaultClient) as? Int ?? 0
            guard UserDefaults.standard.object(forKey: "lab-started") != nil else {
                return note("-lab-started is missing, so there is no moment to count from. Tries: \(tries)")
            }
            let passed = Date().timeIntervalSince1970 - UserDefaults.standard.double(forKey: "lab-started")
            switch tries {
            case ..<0: note("no answer: the harmless address didn't arrive either, so this says nothing about blocking")
            case 0: note("never protected, gave up after \(passed) s")
            default: note("protected \(passed) s after launch, at try \(tries)")
            }
        } catch {
            note("protection couldn't be measured: \(error.localizedDescription)")
        }
    }

    /// Returns the longest time the main thread was too busy to answer, until the task is cancelled.
    private static func longestPause() async -> Duration {
        let clock = ContinuousClock(), beat = Duration.milliseconds(4)
        var longest = Duration.zero, last = clock.now
        while !Task.isCancelled {
            try? await Task.sleep(for: beat, tolerance: .zero)
            longest = max(longest, clock.now - last - beat)
            last = clock.now
        }
        return longest
    }

    /// Opens the page once and writes down how long it took and what it loaded.
    private func measure(_ address: URL, in webView: WKWebView, run: Int, settle: Int) async {
        let clock = ContinuousClock()
        let start = clock.now
        guard await finished(webView.load(URLRequest(url: address)), in: webView) else {
            return note("run \(run): the page didn't finish, so it has no time")
        }
        let duration = clock.now - start
        try? await Task.sleep(for: .seconds(settle))
        do {
            let result = try await webView.callAsyncJavaScript(Self.probe, contentWorld: .defaultClient)
            note("run \(run): finished in \(duration), \(result.map { "\($0)" } ?? "no answer from the page")")
            let from = UserDefaults.standard.double(forKey: "lab-video-from")
            guard from > 0 else { return }
            let video = try await webView.callAsyncJavaScript(
                Self.playback, arguments: ["from": from], contentWorld: .defaultClient)
            note("  video from \(from): \(video.map { "\($0)" } ?? "no answer from the page")")
        } catch {
            note("run \(run): finished in \(duration), but the page couldn't be read: \(error.localizedDescription)")
        }
    }

    /// Counts what the page loaded, and asks one harmless server for three addresses to see which arrive.
    ///
    /// Two of them match the path rules of uBlock's lists. Paths show the extension's own work even on a network that
    /// already blocks the servers of advertisers. A page's scripts can't replace the functions used here,
    /// but they can still change the elements and the list of resources it reads. So the counts mean something only for a page with no reason to lie.
    private static let probe = """
        const reach = async (address) => {
            try { await fetch(address, { mode: "no-cors", cache: "no-store" }); return "arrived"; }
            catch { return "blocked"; }
        };
        const entries = performance.getEntriesByType("resource");
        return JSON.stringify({
            resources: entries.length,
            hosts: new Set(entries.map(e => new URL(e.name).host)).size,
            kilobytes: Math.round(entries.reduce((sum, e) => sum + e.transferSize, 0) / 1024),
            frames: document.querySelectorAll("iframe").length,
            adPath: await reach("https://example.com/adspop.js"),
            trackerPath: await reach("https://example.com/?a=1&action=js_stats"),
            harmlessPath: await reach("https://example.com/other.js"),
            sponsorBlock: document.querySelectorAll("#previewbar, .sponsorSkipButton, #startSegmentButton, .playerButton").length,
            sponsorSegments: document.querySelectorAll("#previewbar li, #previewbar .previewbar").length
        });
        """

    /// Plays the page's video without sound from a moment, and tells where it is six seconds later.
    private static let playback = """
        const video = document.querySelector("video");
        if (!video) { return "no video"; }
        video.muted = true;
        video.currentTime = from;
        await video.play().catch(() => {});
        await new Promise(done => setTimeout(done, 6000));
        return `now at ${video.currentTime.toFixed(1)} of ${video.duration.toFixed(0)}, paused ${video.paused}`;
        """

    /// Tells what an extension's page finds in both of its stores, and leaves a new value in each.
    private static let memory = """
        const page = localStorage.getItem("lab");
        const { lab: extension } = await browser.storage.local.get("lab");
        localStorage.setItem("lab", next);
        await browser.storage.local.set({ lab: next });
        return `page storage ${page}, extension storage ${extension}, now saving ${next}`;
        """

    private func note(_ line: String) {
        log.append(line)
        print(line)
        // `stdout` is a global variable from C, which Swift can't prove safe. Only the main actor uses it here.
        unsafe fflush(stdout)
    }
}

extension ExtensionsExperiment: WKNavigationDelegate {
    /// Waits until one load ends, for a minute at most.
    ///
    /// A page can start other loads, and an old one can fail late. Those don't count.
    ///
    /// - Returns: `true` if that load finished, `false` if it failed, never started or took too long.
    private func finished(_ navigation: WKNavigation?, in webView: WKWebView) async -> Bool {
        guard let navigation else { return false }
        let limit = Task {
            try? await Task.sleep(for: .seconds(60))
            if !Task.isCancelled, end(navigation, finished: false) { note("gave up after a minute") }
        }
        defer { limit.cancel() }
        return await withCheckedContinuation { continuation in
            waiting = Waiting(webView: webView, navigation: navigation, continuation: continuation)
        }
    }

    /// Ends the wait if it was for this load.
    ///
    /// - Returns: `true` if it was.
    @discardableResult
    private func end(_ navigation: WKNavigation?, finished: Bool) -> Bool {
        guard let waiting, waiting.navigation === navigation else { return false }
        self.waiting = nil
        waiting.continuation.resume(returning: finished)
        return true
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation?) {
        end(navigation, finished: true)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation?, withError error: any Error) {
        let wasWaited = end(navigation, finished: false)
        note("\(wasWaited ? "failed" : "another load failed"): \(error.localizedDescription)")
    }

    func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation?, withError error: any Error
    ) {
        let wasWaited = end(navigation, finished: false)
        note("\(wasWaited ? "failed early" : "another load failed early"): \(error.localizedDescription)")
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        note("the page's process ended")
        if let waiting, waiting.webView === webView { end(waiting.navigation, finished: false) }
    }
}

extension ExtensionsExperiment: WKWebExtensionControllerDelegate {
    func webExtensionController(
        _ controller: WKWebExtensionController, openWindowsFor extensionContext: WKWebExtensionContext
    ) -> [any WKWebExtensionWindow] {
        window.map { [$0] } ?? []
    }

    func webExtensionController(
        _ controller: WKWebExtensionController, focusedWindowFor extensionContext: WKWebExtensionContext
    ) -> (any WKWebExtensionWindow)? {
        window
    }

    func webExtensionController(
        _ controller: WKWebExtensionController, openNewTabUsing configuration: WKWebExtension.TabConfiguration,
        for extensionContext: WKWebExtensionContext
    ) async throws -> (any WKWebExtensionTab)? {
        note("\(extensionContext.webExtension.displayName ?? "?") asked for a new tab. Refused")
        return nil
    }

    func webExtensionController(
        _ controller: WKWebExtensionController, promptForPermissions permissions: Set<WKWebExtension.Permission>,
        in tab: (any WKWebExtensionTab)?, for extensionContext: WKWebExtensionContext
    ) async -> (Set<WKWebExtension.Permission>, Date?) {
        note("\(extensionContext.webExtension.displayName ?? "?") asked for \(permissions.map(\.rawValue)). Refused")
        return ([], nil)
    }

    func webExtensionController(
        _ controller: WKWebExtensionController,
        promptForPermissionMatchPatterns matchPatterns: Set<WKWebExtension.MatchPattern>,
        in tab: (any WKWebExtensionTab)?, for extensionContext: WKWebExtensionContext
    ) async -> (Set<WKWebExtension.MatchPattern>, Date?) {
        note(
            "\(extensionContext.webExtension.displayName ?? "?") asked for the sites \(matchPatterns.map(\.string)). Refused"
        )
        return ([], nil)
    }
}
