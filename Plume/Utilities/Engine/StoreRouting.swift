#if PLUME_STORE
    import Network
    import WebKit

    /// Whether a page may open in the App Store version, which connects directly and offers no proxies.
    ///
    /// Apple gives no public way to stop WebRTC from showing the real address, so a proxy here could promise more
    /// than it does. What stays is one safety check on the Mac: rules saved by the version from the website are never
    /// dropped in silence.
    nonisolated enum ProxyDecision: Equatable, Sendable {
        /// Why nothing opens.
        nonisolated enum BlockReason: Equatable, Sendable {
            /// The person’s saved rules can’t be followed by this version.
            case savedRules
        }

        /// The page connects like any other app.
        case direct
        /// The page must not open.
        case blocked(BlockReason)

        /// Whether the decision keeps traffic on this device.
        var isFailClosed: Bool { self != .direct }
    }

    /// Holds every page until the person decides about proxy rules from another version of Plume.
    @Observable final class ProxyController {
        /// Whether nothing may open yet.
        ///
        /// Always false on iPhone and iPad, where no other version exists.
        private(set) var closed = false
        /// Changes when pages may open again, so work from before doesn’t continue.
        private(set) var revision: UInt64 = 1
        @ObservationIgnored private var observers: [UUID: () -> Void] = [:]

        /// Whether iCloud may be used.
        ///
        /// It waits like everything else.
        var allowsCloud: Bool { !closed }

        #if os(macOS)
            private let choice: SealedSwitch

            /// Looks once for rules that the version from the website saved.
            ///
            /// - Parameter defaults: Where that version keeps its sealed rules.
            init(defaults: UserDefaults = .standard) {
                choice = SealedSwitch(key: "store.direct", safe: false, defaults: defaults, hadPlainValue: false)
                let key = "proxy.policy.v1"
                // Rules that were there and are gone count too, because something outside Plume removed them.
                let saved = defaults.object(forKey: key) != nil || (try? DecisionReceipt.exists(key)) != false
                closed = saved && !choice.read()
            }

            /// Opens pages without the saved rules, which stay untouched for the other version.
            func browseDirectly() {
                guard closed else { return }
                choice.write(true)
                closed = false
                revision &+= 1
                for observer in Array(observers.values) { observer() }
            }
        #endif

        /// Reports the moment when pages may open again.
        ///
        /// - Parameter handler: Called after the person’s choice.
        /// - Returns: Token to pass to ``removeObserver(_:)``.
        func addObserver(_ handler: @escaping () -> Void) -> UUID {
            let token = UUID()
            observers[token] = handler
            return token
        }

        /// Removes an observer.
        ///
        /// - Parameter token: Token returned by ``addObserver(_:)``.
        func removeObserver(_ token: UUID) { observers[token] = nil }

        /// Decides about one address.
        ///
        /// - Parameters:
        ///   - url: The address, which makes no difference in this version.
        ///   - spaceID: The space, which makes no difference in this version.
        /// - Returns: Blocked while the person hasn’t decided.
        func decision(for url: URL, spaceID: UUID?) -> ProxyDecision { closed ? .blocked(.savedRules) : .direct }
    }

    /// Applies the decision above to one space’s website storage.
    final class WebKitProxyBridge {
        /// The answer for one navigation.
        enum NavigationPreparation: Equatable {
            /// The page may open.
            case allow(ProxyDecision)
            /// The page must not open.
            case block(ProxyDecision)
        }

        /// The app-wide decision.
        let controller: ProxyController
        /// The owning space, absent for private windows and previews.
        let spaceID: UUID?
        /// Choices about files on this device, present only for an ordinary space.
        var htmlPermissions: HTMLPermissions?
        private var token: UUID?

        /// Connects one space to the app-wide decision.
        ///
        /// - Parameters:
        ///   - controller: The app-wide decision.
        ///   - spaceID: The owning space, or nil for a temporary session.
        init(controller: ProxyController, spaceID: UUID?) {
            self.controller = controller
            self.spaceID = spaceID
        }

        isolated deinit { if let token { controller.removeObserver(token) } }

        /// The number of the current decision.
        var revision: UInt64 { controller.revision }
        /// Every change counts as another route.
        var route: UInt64 { revision }
        /// Whether calls must end.
        var restrictPeers: Bool { controller.closed }
        /// Whether nothing may open.
        var lockedOut: Bool { controller.closed }
        /// Whether files may be downloaded.
        var allowsDownloads: Bool { !controller.closed }

        /// Makes the same decision for a session with its own website storage.
        func separate() -> WebKitProxyBridge { WebKitProxyBridge(controller: controller, spaceID: spaceID) }

        /// Whether one file may be downloaded.
        ///
        /// - Parameter url: A checked HTTPS address.
        /// - Returns: False while nothing may open.
        func allowsDownload(_ url: URL) -> Bool { allowsDownloads }

        /// Reports the moment when pages may open again.
        ///
        /// - Parameters:
        ///   - pages: Unused here, because opening pages never interrupts one.
        ///   - handler: Called after the person’s choice.
        func observeUpdates(pages: @escaping () -> Int = { 0 }, _ handler: @escaping () -> Void) {
            if let token { controller.removeObserver(token) }
            token = controller.addObserver(handler)
        }

        /// Keeps a store offline while nothing may open.
        ///
        /// - Parameter store: Website storage that is about to be used.
        func apply(to store: WKWebsiteDataStore) {
            store.proxyConfigurations = controller.closed ? [.nowhere] : []
        }

        /// Checks one navigation.
        ///
        /// - Parameters:
        ///   - url: The address about to open.
        ///   - store: The page’s website storage.
        ///   - view: The page.
        /// - Returns: Blocked while the person hasn’t decided.
        func prepareNavigation(to url: URL, store: WKWebsiteDataStore, view: WKWebView) async -> NavigationPreparation {
            let decision = controller.decision(for: url, spaceID: spaceID)
            return decision.isFailClosed ? .block(decision) : .allow(decision)
        }

        /// Confirms that a page needs no extra rules in this version.
        ///
        /// - Parameter view: The page.
        /// - Returns: False while nothing may open.
        @discardableResult
        func syncSubresourceRules(on view: WKWebView) async -> Bool { !controller.closed }

        /// Does nothing, because no rules were added to the page.
        ///
        /// - Parameter view: The closing page.
        func detach(_ view: WKWebView) {}

        /// Explains a failed load.
        ///
        /// - Parameters:
        ///   - url: The address that failed.
        ///   - error: The error from WebKit.
        /// - Returns: The block, or nil when the failure has another cause.
        func classifyFailure(for url: URL?, error: any Error) -> PageFailure? {
            controller.closed ? .proxyBlocked : nil
        }
    }
#endif
