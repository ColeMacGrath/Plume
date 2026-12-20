import WebKit

/// The live ordinary tabs exposed to approved extensions in one space.
final class ExtensionWindows: NSObject, WKWebExtensionControllerDelegate {
    private var windows: [UUID: ExtensionWindow] = [:]
    private var pages: [ObjectIdentifier: ExtensionTab] = [:]
    private weak var selected: ExtensionWindow?
    private weak var popup: NSPopover?
    private weak var requested: WKWebExtensionContext?
    private weak var source: ExtensionTab?
    private weak var popupOwner: WKWebExtensionContext?
    private var actionGeneration = UUID()
    private var openSettings: ((URL?, () -> Bool) async -> ExtensionOptions?)?

    /// Connects a live tab after configuring its owning controller.
    ///
    /// - Parameters:
    ///   - view: The ordinary page, retained by the browser.
    ///   - id: An in-memory window identity.
    func opened(_ view: WKWebView, in id: UUID) {
        guard let host = view.configuration.webExtensionController else { return }
        let window = windows[id] ?? ExtensionWindow()
        if windows[id] == nil {
            windows[id] = window
            host.didOpenWindow(window)
        }
        let tab = ExtensionTab()
        tab.view = view
        tab.parent = window
        pages[ObjectIdentifier(view)] = tab
        window.pages.append(tab)
        host.didOpenTab(tab)
        if window.current == nil { select(view, focused: selected === window) }
    }

    /// Reports a selected page and changes in keyboard focus.
    ///
    /// - Parameters:
    ///   - view: The selected page.
    ///   - focused: Whether this browser window has focus.
    func select(_ view: WKWebView, focused: Bool) {
        guard let tab = pages[ObjectIdentifier(view)], let window = tab.parent,
            let host = view.configuration.webExtensionController
        else { return }
        if window.current !== tab {
            if source === window.current { dismiss() }
            let old = window.current
            window.current = tab
            host.didActivateTab(tab, previousActiveTab: old)
        }
        if focused && selected !== window {
            selected = window
            host.didFocusWindow(window)
        } else if !focused && selected === window {
            selected = nil
            host.didFocusWindow(nil)
        }
    }

    /// Reports only changes actually observed by the engine.
    ///
    /// - Parameters:
    ///   - property: The changed field.
    ///   - view: Its owner.
    func changed(_ property: WKWebExtension.TabChangedProperties, in view: WKWebView) {
        guard let tab = pages[ObjectIdentifier(view)] else { return }
        view.configuration.webExtensionController?.didChangeTabProperties(property, for: tab)
    }

    /// Forgets a sleeping or closed document before losing its web view.
    ///
    /// - Parameter view: The document leaving this space.
    func closed(_ view: WKWebView) {
        guard let tab = pages.removeValue(forKey: ObjectIdentifier(view)), let window = tab.parent,
            let host = view.configuration.webExtensionController
        else { return }
        if source === tab { dismiss() }
        window.pages.removeAll { $0 === tab }
        if window.current === tab { window.current = nil }
        host.didCloseTab(tab, windowIsClosing: window.pages.isEmpty)
        if window.pages.isEmpty {
            if selected === window { selected = nil; host.didFocusWindow(nil) }
            host.didCloseWindow(window)
            windows = windows.filter { $0.value !== window }
        }
    }

    /// Runs a sidebar action for the foreground tab only.
    ///
    /// - Parameters:
    ///   - context: The approved extension.
    ///   - id: The window displaying the control.
    ///   - options: Revalidates and opens this provider’s settings in the originating window.
    func perform(
        _ context: WKWebExtensionContext, in id: UUID, options: @escaping (URL?, () -> Bool) async -> ExtensionOptions?
    ) {
        guard let window = windows[id], let tab = window.current, let view = tab.view,
            let content = NSApplication.shared.keyWindow?.contentView, view.isDescendant(of: content),
            !view.isHiddenOrHasHiddenAncestor, context.isLoaded, context.errors.isEmpty,
            let owner = context.webExtensionController, view.configuration.webExtensionController === owner
        else { return }
        dismiss()
        openSettings = options
        requested = context
        source = tab
        context.performAction(for: tab)
    }

    /// Removes any visible popup and pending presentation authority.
    func dismiss() {
        actionGeneration = UUID()
        requested = nil
        source = nil
        popupOwner = nil
        openSettings = nil
        let old = popup
        popup = nil
        old?.close()
    }

    func webExtensionController(
        _ controller: WKWebExtensionController, presentActionPopup action: WKWebExtension.Action,
        for context: WKWebExtensionContext
    ) async throws {
        guard requested === context, let source, source.parent?.current === source,
            let view = source.view, let content = NSApplication.shared.keyWindow?.contentView,
            view.isDescendant(of: content), !view.isHiddenOrHasHiddenAncestor, context.errors.isEmpty,
            action.associatedTab == nil || action.associatedTab === source,
            context.isLoaded, context.webExtensionController === controller,
            view.configuration.webExtensionController === controller, action.webExtensionContext === context,
            action.presentsPopup, let anchor = Self.popupAnchor(for: view, in: content),
            let panel = action.popupPopover
        else { throw URLError(.cancelled) }
        requested = nil
        popupOwner = context
        popup = panel
        panel.show(relativeTo: anchor, of: content, preferredEdge: .maxX)
        guard panel.isShown else {
            dismiss()
            throw URLError(.cancelled)
        }
    }

    private func currentSource(_ source: ExtensionTab, controller: WKWebExtensionController) -> Bool {
        guard source.parent?.current === source, let view = source.view,
            pages[ObjectIdentifier(view)] === source, !view.isHiddenOrHasHiddenAncestor,
            view.configuration.webExtensionController === controller
        else { return false }
        return NSApplication.shared.windows.contains {
            guard $0.isVisible, let content = $0.contentView else { return false }
            return view.isDescendant(of: content)
        }
    }

    private func optionsSource(_ context: WKWebExtensionContext, controller: WKWebExtensionController) -> ExtensionTab?
    {
        guard popupOwner === context, popup?.isShown == true, let source, currentSource(source, controller: controller),
            ExtensionOptions.verifiedURL(nil, context: context, controller: controller) != nil
        else { return nil }
        return source
    }

    private func openOptions(
        _ address: URL?, source: ExtensionTab, context: WKWebExtensionContext, controller: WKWebExtensionController
    ) async throws -> ExtensionOptions {
        guard let openSettings, let window = source.parent else { throw URLError(.cancelled) }
        dismiss()
        let generation = actionGeneration
        guard
            let page = await openSettings(
                address,
                { [weak self, weak source] in
                    guard let self, let source else { return false }
                    return actionGeneration == generation && currentSource(source, controller: controller)
                        && ExtensionOptions.verifiedURL(address, context: context, controller: controller) != nil
                })
        else { throw URLError(.cancelled) }
        page.bind(to: window)
        return page
    }

    func webExtensionController(
        _ controller: WKWebExtensionController, openOptionsPageFor context: WKWebExtensionContext
    ) async throws {
        guard let source = optionsSource(context, controller: controller) else { throw URLError(.cancelled) }
        _ = try await openOptions(nil, source: source, context: context, controller: controller)
    }

    /// Places the popup just inside the document, clear of the sidebar and any clipped split edge.
    ///
    /// - Parameters:
    ///   - view: The selected web view, which can extend beneath the sidebar.
    ///   - content: Its browser window’s content view.
    /// - Returns: A visible anchor in window content coordinates, or nil when fully obscured.
    static func popupAnchor(for view: WKWebView, in content: NSView) -> NSRect? {
        let viewport = view.bounds
        let left = viewport.minX + view.obscuredContentInsets.left
        let exposed = NSRect(
            x: left, y: viewport.minY, width: max(0, viewport.maxX - left), height: viewport.height)
        let document = view.convert(view.visibleRect.intersection(exposed), to: content)
        let visible = document.intersection(content.visibleRect).intersection(content.bounds)
        guard visible.width >= 2, visible.height >= 2 else { return nil }
        let offset = min(24, visible.height / 2)
        let y = content.isFlipped ? visible.minY + offset : visible.maxY - offset
        return NSRect(x: visible.minX + 1, y: y, width: 1, height: 1)
    }

    func webExtensionController(
        _ controller: WKWebExtensionController, sendMessage message: Any,
        toApplicationWithIdentifier applicationIdentifier: String?, for context: WKWebExtensionContext
    ) async throws -> Any? { throw URLError(.cancelled) }

    func webExtensionController(
        _ controller: WKWebExtensionController, connectUsing port: WKWebExtension.MessagePort,
        for context: WKWebExtensionContext
    ) async throws { throw URLError(.cancelled) }

    func webExtensionController(
        _ controller: WKWebExtensionController, openWindowsFor context: WKWebExtensionContext
    ) -> [any WKWebExtensionWindow] { Array(windows.values) }

    func webExtensionController(
        _ controller: WKWebExtensionController, focusedWindowFor context: WKWebExtensionContext
    ) -> (any WKWebExtensionWindow)? { selected }

    func webExtensionController(
        _ controller: WKWebExtensionController, openNewTabUsing configuration: WKWebExtension.TabConfiguration,
        for context: WKWebExtensionContext
    ) async throws -> (any WKWebExtensionTab)? {
        guard let source = optionsSource(context, controller: controller), let address = configuration.url,
            configuration.window == nil || configuration.window === source.parent,
            configuration.parentTab == nil || configuration.parentTab === source,
            configuration.shouldBeActive, !configuration.shouldBePinned, !configuration.shouldBeMuted,
            !configuration.shouldReaderModeBeActive,
            ExtensionOptions.verifiedURL(address, context: context, controller: controller) != nil
        else { return nil }
        return try await openOptions(address, source: source, context: context, controller: controller)
    }

    func webExtensionController(
        _ controller: WKWebExtensionController, promptForPermissionToAccess urls: Set<URL>,
        in tab: (any WKWebExtensionTab)?, for context: WKWebExtensionContext
    ) async -> (Set<URL>, Date?) { ([], nil) }

    func webExtensionController(
        _ controller: WKWebExtensionController, promptForPermissions permissions: Set<WKWebExtension.Permission>,
        in tab: (any WKWebExtensionTab)?, for context: WKWebExtensionContext
    ) async -> (Set<WKWebExtension.Permission>, Date?) { ([], nil) }

    func webExtensionController(
        _ controller: WKWebExtensionController,
        promptForPermissionMatchPatterns patterns: Set<WKWebExtension.MatchPattern>,
        in tab: (any WKWebExtensionTab)?, for context: WKWebExtensionContext
    ) async -> (Set<WKWebExtension.MatchPattern>, Date?) { ([], nil) }
}

private final class ExtensionTab: NSObject, WKWebExtensionTab {
    weak var view: WKWebView?
    weak var parent: ExtensionWindow?

    func window(for context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { parent }
    func indexInWindow(for context: WKWebExtensionContext) -> Int { parent?.pages.firstIndex(of: self) ?? 0 }
    func webView(for context: WKWebExtensionContext) -> WKWebView? { view }
    func title(for context: WKWebExtensionContext) -> String? { view?.title }
    func url(for context: WKWebExtensionContext) -> URL? { view?.url }
    func isLoadingComplete(for context: WKWebExtensionContext) -> Bool { view?.isLoading == false }
    func isSelected(for context: WKWebExtensionContext) -> Bool { parent?.current === self }
}

private final class ExtensionWindow: NSObject, WKWebExtensionWindow {
    var pages: [ExtensionTab] = []
    weak var current: ExtensionTab?
    func tabs(for context: WKWebExtensionContext) -> [any WKWebExtensionTab] { pages }
    func activeTab(for context: WKWebExtensionContext) -> (any WKWebExtensionTab)? { current }
    func windowType(for context: WKWebExtensionContext) -> WKWebExtension.WindowType { .normal }
    func windowState(for context: WKWebExtensionContext) -> WKWebExtension.WindowState { .normal }
    func isPrivate(for context: WKWebExtensionContext) -> Bool { false }
}
