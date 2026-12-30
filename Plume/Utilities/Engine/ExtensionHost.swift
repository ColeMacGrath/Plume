import Observation
import WebKit

/// The state of an installed extension in one ordinary space.
enum AddonState: Equatable {
    /// No current approval.
    case off
    /// Waiting for an idle presentation.
    case waiting
    /// Reading and verifying the installed code.
    case inspecting
    /// Waiting for explicit consent to the exact mandatory rights.
    case review(ExtensionRights)
    /// Running with the displayed mandatory rights.
    case loaded(ExtensionRights)
    /// Needs mandatory access that Plume doesn’t offer.
    case unsupported([String])
    /// Unavailable, untrusted, or reporting a runtime error.
    case failed
    /// WebKit could not release the extension.
    case restart
}

/// Validates, loads and retires signed Safari extensions one at a time in an ordinary profile.
@Observable final class ExtensionHost: NSObject {
    /// The controller assigned before each ordinary view is initialized.
    let controller: WKWebExtensionController
    /// The live window and tab adapters for this controller.
    let windows = ExtensionWindows()
    /// Presentation state, independent of any claims by the website.
    private(set) var states: [BrowserAddon: AddonState] = [:]
    /// The Safari extensions found in Applications, sorted by name.
    ///
    /// Nil until the first search ends.
    private(set) var installed: [BrowserAddon]?
    /// Whether an earlier approval still needs a search or a load.
    var pending: Bool { installed == nil ? !records.isEmpty : states.values.contains(.waiting) }
    /// Whether a verification or load is in progress.
    private(set) var busy = false
    private let profile: UUID
    private let approvals: LocalStorage?
    private let search: @Sendable () async -> [BrowserAddon]
    @ObservationIgnored private var clearing = false
    @ObservationIgnored private var signatures: [BrowserAddon: Data] = [:]
    @ObservationIgnored private var rechecking = false
    @ObservationIgnored private var generation: [BrowserAddon: UUID] = [:]
    @ObservationIgnored private var loaded: [BrowserAddon: WKWebExtensionContext] = [:]

    /// Creates an empty controller with stable storage, without running extension code.
    ///
    /// - Parameters:
    ///   - profile: The ordinary space.
    ///   - store: Its website data boundary, shared by every page an extension opens in this space.
    ///   - approvals: The installation’s storage actor, absent when activation must fail closed.
    ///   - search: Lists installed extensions. Tests supply their own.
    init(
        profile: UUID, store: WKWebsiteDataStore, approvals: LocalStorage?,
        search: @escaping @Sendable () async -> [BrowserAddon] = { await BrowserAddon.installed() }
    ) {
        self.profile = profile
        self.approvals = approvals
        self.search = search
        let config = WKWebExtensionController.Configuration(identifier: profile)
        config.defaultWebsiteDataStore = store
        // Background and popup views are built from this configuration, which otherwise uses the app-wide store.
        // Without site isolation, WebKit also raises an exception when related extension views have different stores.
        let pages = WKWebViewConfiguration()
        pages.websiteDataStore = store
        config.webViewConfiguration = pages
        controller = WKWebExtensionController(configuration: config)
        super.init()
        controller.delegate = windows
    }

    /// Searches Applications again and stops any extension whose app was removed.
    ///
    /// A removed extension keeps its sealed approval, so an app update in progress never revokes access.
    /// Loading it again still requires the same developer, identifier, signature and access.
    func refresh() async {
        guard !clearing else { return }
        // A withdrawal that couldn’t be recorded earlier is tried again. An inspection may be recording a new one.
        for record in records where !busy && UserDefaults.standard.data(forKey: prefix + record)?.isEmpty == true {
            _ = await withdraw(record)
        }
        let found = await search()
        guard !Task.isCancelled, !clearing else { return }
        for addon in states.keys where !found.contains(addon) {
            generation[addon] = nil
            if stop(addon) { states[addon] = nil }
        }
        for addon in found where states[addon] == nil {
            states[addon] = record(addon) == nil ? .off : .waiting
        }
        if installed != found { installed = found }
    }

    @ObservationIgnored private var options: [BrowserAddon: NSHashTable<ExtensionOptions>] = [:]

    /// Checks for a provider-supplied settings page without creating a view.
    ///
    /// - Parameter addon: The provider displayed in this space.
    /// - Returns: True for a loaded extension with an options page.
    func hasOptions(_ addon: BrowserAddon) -> Bool {
        guard case .loaded = states[addon] else { return false }
        return loaded[addon]?.optionsPageURL != nil
    }

    /// Rechecks the signature and live context before opening the signed options page.
    ///
    /// - Parameters:
    ///   - addon: The enabled provider chosen in Extensions.
    ///   - requested: The declared page or an anchor requested from the provider's own action.
    ///   - existing: A document already open in the originating window, if any.
    /// - Returns: The settings presentation, or nil if validation failed or the space changed.
    func openOptions(_ addon: BrowserAddon, requested: URL? = nil, existing: ExtensionOptions? = nil) async
        -> ExtensionOptions?
    {
        guard !clearing, hasOptions(addon), let context = loaded[addon], let prior = signatures[addon]
        else { return nil }
        let current = await addon.signature()
        guard !Task.isCancelled, !clearing, loaded[addon] === context, hasOptions(addon) else { return nil }
        guard current == prior else {
            await disable(addon)
            if states[addon] != .restart { states[addon] = .failed }
            return nil
        }
        guard ExtensionOptions.verifiedURL(requested, context: context, controller: controller) != nil else {
            return nil
        }
        if let existing { return existing.belongs(to: context, in: controller) ? existing : nil }
        guard let page = ExtensionOptions(context: context, controller: controller, requested: requested) else {
            return nil
        }
        let pages = options[addon] ?? NSHashTable<ExtensionOptions>.weakObjects()
        pages.add(page)
        options[addon] = pages
        return page
    }

    private var prefix: String { "addons.\(profile.uuidString)." }
    private var names: String { "addon-names.\(profile.uuidString)" }
    private func key(_ addon: BrowserAddon) -> String { prefix + addon.record }

    // Includes approvals for extensions that are no longer installed.
    private var records: [String] {
        UserDefaults.standard.dictionaryRepresentation().keys.filter { $0.hasPrefix(prefix) }
            .map { String($0.dropFirst(prefix.count)) }
    }

    /// Takes back an approval, so no earlier copy of the preferences can grant access again.
    ///
    /// An empty record stays in its place until the receipt says so too.
    ///
    /// - Parameter record: The stored name of the provider.
    /// - Returns: Whether the receipt was replaced.
    private func withdraw(_ record: String) async -> Bool {
        UserDefaults.standard.set(Data(), forKey: prefix + record)
        do { try await approvals?.revokeApproval(record, space: profile) } catch { return false }
        // Someone may have approved it again meanwhile.
        if UserDefaults.standard.data(forKey: prefix + record)?.isEmpty == true {
            UserDefaults.standard.removeObject(forKey: prefix + record)
        }
        return true
    }

    // Presence only schedules validation. It never authorizes a web extension.
    private func record(_ addon: BrowserAddon) -> Data? {
        guard let data = UserDefaults.standard.data(forKey: key(addon)), (28...65564).contains(data.count) else {
            return nil
        }
        return data
    }

    /// Returns a new extension origin unrelated to its persistent storage identifier.
    ///
    /// - Returns: A fresh Safari-compatible address or nil if it cannot be built.
    static func origin() -> URL? {
        WKWebExtension.MatchPattern.registerCustomURLScheme("safari-web-extension")
        return URL(string: "safari-web-extension://\(UUID().uuidString.lowercased())/")
    }

    /// Stops a provider if an update replaced its signed code while the window was inactive.
    func revalidate() async {
        guard !rechecking, !signatures.isEmpty else { return }
        rechecking = true
        defer { rechecking = false }
        for (addon, prior) in signatures {
            let current = await addon.signature()
            guard !Task.isCancelled else { return }
            guard prior == signatures[addon], current != prior else { continue }
            guard stop(addon) else { continue }
            guard current != nil else {
                states[addon] = .failed
                continue
            }
            states[addon] = .waiting
            await inspect(addon)
        }
    }

    /// Resumes only already approved installations after the visible page settles.
    func resume() async {
        if installed == nil { await refresh() }
        for addon in installed ?? [] where states[addon] == .waiting {
            guard !Task.isCancelled, !busy else { return }
            await inspect(addon)
            await Task.yield()
        }
    }

    /// Revalidates before reviewing, loading or accepting new permissions.
    ///
    /// - Parameters:
    ///   - addon: The requested signed bundle.
    ///   - consent: The exact rights shown and accepted in this space, if any.
    func inspect(_ addon: BrowserAddon, consent: ExtensionRights? = nil) async {
        guard !clearing, !busy, loaded[addon] == nil, states[addon] != .restart else { return }
        if let consent, states[addon] != .review(consent) { return }
        busy = true
        let token = UUID()
        generation[addon] = token
        states[addon] = .inspecting
        defer {
            busy = false
            if states[addon] == .inspecting { states[addon] = record(addon) == nil ? .off : .waiting }
        }
        do {
            guard let signature = await addon.signature(), let bundle = Bundle(url: addon.plugin),
                bundle.bundleIdentifier == addon.pluginID
            else { throw Failure.identity }
            try Task.checkCancellation()
            guard token == generation[addon] else { return }
            // The signature has just proved the developer. A review below may remove the earlier approval.
            var names = UserDefaults.standard.dictionary(forKey: names) as? [String: String] ?? [:]
            let name = addon.storageName(known: record(addon) != nil, in: &names)
            UserDefaults.standard.set(names, forKey: self.names)
            let plugin = try await WKWebExtension(appExtensionBundle: bundle)
            guard plugin.errors.isEmpty else { throw Failure.identity }
            let rights = ExtensionRights(
                permissions: plugin.requestedPermissions.map(\.rawValue).sorted(),
                sites: plugin.allRequestedMatchPatterns.map(\.string).sorted())
            guard rights.unavailable.isEmpty else {
                guard token == generation[addon], !Task.isCancelled else { return }
                states[addon] = .unsupported(rights.unavailable)
                // The next search tries again when this fails.
                _ = await withdraw(addon.record)
                return
            }
            guard rights.supported, let origin = Self.origin() else { throw Failure.identity }
            guard token == generation[addon], !Task.isCancelled else { return }
            guard let approvals else { throw Failure.identity }
            let approval: Data
            if rights.matches(consent) {
                approval = try await approvals.protectApproval(rights, addon: addon, space: profile)
            } else if let saved = record(addon),
                await approvals.acceptsApproval(saved, for: rights, addon: addon, space: profile)
            {
                approval = saved
            } else {
                guard token == generation[addon], !Task.isCancelled else { return }
                if UserDefaults.standard.object(forKey: key(addon)) != nil {
                    guard await withdraw(addon.record) else { throw Failure.identity }
                    guard token == generation[addon], !Task.isCancelled else { return }
                }
                states[addon] = .review(rights)
                return
            }
            guard token == generation[addon], !Task.isCancelled else { return }
            guard await addon.signature() == signature else { throw Failure.identity }
            guard token == generation[addon], !Task.isCancelled else { return }
            let context = WKWebExtensionContext(for: plugin)
            context.uniqueIdentifier = name
            context.baseURL = origin
            context.hasAccessToPrivateData = false
            for right in plugin.requestedPermissions { context.setPermissionStatus(.grantedExplicitly, for: right) }
            for site in plugin.allRequestedMatchPatterns { context.setPermissionStatus(.grantedExplicitly, for: site) }
            try controller.load(context)
            loaded[addon] = context
            signatures[addon] = signature
            NotificationCenter.default.addObserver(
                self, selector: #selector(errorsChanged(_:)),
                name: WKWebExtensionContext.errorsDidUpdateNotification, object: context)
            guard context.errors.isEmpty else { throw Failure.context }
            try await context.loadBackgroundContent()
            guard token == generation[addon], loaded[addon] === context else { return }
            guard context.isLoaded, context.errors.isEmpty, !context.hasAccessToPrivateData else {
                throw Failure.context
            }
            UserDefaults.standard.set(approval, forKey: key(addon))
            states[addon] = .loaded(rights)
        } catch {
            guard token == generation[addon], !Task.isCancelled || loaded[addon] != nil else { return }
            if stop(addon) { states[addon] = .failed }
        }
    }

    /// Disables a provider immediately and removes its permission record.
    ///
    /// - Parameter addon: The extension to disable.
    func disable(_ addon: BrowserAddon) async {
        generation[addon] = nil
        // Even an extension that WebKit can’t release yet has lost its approval for the next start.
        let isStopped = stop(addon)
        if isStopped { states[addon] = .off }
        if await !withdraw(addon.record), isStopped, states[addon] == .off { states[addon] = .failed }
    }

    /// Prevents a provider from reopening while its address or storage changes.
    ///
    /// - Throws: An error when a context could not be unloaded.
    func beginClearing() throws {
        guard !clearing else { throw Failure.context }
        try retireOrigins()
        clearing = true
    }

    /// Allows a subsequent activation to use fresh addresses.
    func endClearing() { clearing = false }

    /// Removes provider state, including dormant extensions in the same space.
    ///
    /// - Returns: True only when deletion reports no errors and no stored bytes remain.
    func eraseProviderData() async -> Bool {
        guard clearing, loaded.isEmpty else { return false }
        for addon in states.keys { await disable(addon) }
        for record in self.records {
            guard await withdraw(record) else { return false }
        }
        let types = WKWebExtensionController.allExtensionDataTypes
        let records = await controller.dataRecords(ofTypes: types)
        let fetched = records.allSatisfy { $0.errors.isEmpty }
        await controller.removeData(ofTypes: types, from: records)
        let remaining = await controller.dataRecords(ofTypes: types)
        UserDefaults.standard.removeObject(forKey: names)
        return fetched && records.allSatisfy { $0.errors.isEmpty }
            && remaining.allSatisfy { $0.errors.isEmpty && $0.totalSizeInBytes == 0 }
    }

    /// Stops live contexts before deletion so they cannot reuse an old origin.
    ///
    /// - Throws: An error if WebKit still has an active context.
    func retireOrigins() throws {
        generation.removeAll()
        for addon in states.keys {
            guard stop(addon) else { throw Failure.context }
            states[addon] = record(addon) == nil ? .off : .waiting
        }
    }

    /// Stops every extension, because its background page keeps the connections that it opened under the old rules.
    ///
    /// Each one starts again with the next settled page. One that WebKit can’t stop asks for a restart of Plume.
    func routeChanged() {
        generation.removeAll()
        for addon in loaded.keys where stop(addon) {
            states[addon] = record(addon) == nil ? .off : .waiting
        }
    }

    /// Runs the user's action only for a currently healthy context.
    ///
    /// - Parameters:
    ///   - addon: The approved provider.
    ///   - id: The requesting ordinary window.
    ///   - options: Opens the isolated settings tab after an action from the matching popup.
    func perform(_ addon: BrowserAddon, in id: UUID, options: @escaping (URL?, () -> Bool) async -> ExtensionOptions?) {
        guard let context = loaded[addon], case .loaded = states[addon] else { return }
        guard context.errors.isEmpty else {
            if stop(addon) { states[addon] = .failed }
            return
        }
        windows.perform(context, in: id, options: options)
    }

    @objc private func errorsChanged(_ notification: Notification) {
        guard let context = notification.object as? WKWebExtensionContext, !context.errors.isEmpty,
            let addon = loaded.first(where: { $0.value === context })?.key
        else { return }
        if stop(addon) { states[addon] = .failed }
    }

    private func stop(_ addon: BrowserAddon) -> Bool {
        guard let context = loaded[addon] else { return true }
        for page in options.removeValue(forKey: addon)?.allObjects ?? [] { page.retire() }
        windows.dismiss()
        NotificationCenter.default.removeObserver(
            self, name: WKWebExtensionContext.errorsDidUpdateNotification,
            object: context)
        do {
            if context.isLoaded { try controller.unload(context) }
            loaded[addon] = nil
            signatures[addon] = nil
            return true
        } catch {
            states[addon] = .restart
            return false
        }
    }

    private enum Failure: Error {
        case identity
        case context
    }
}
