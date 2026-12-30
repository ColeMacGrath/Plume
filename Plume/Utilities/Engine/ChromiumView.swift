import AppKit
import Carbon.HIToolbox
import IOSurface
import QuartzCore
import UniformTypeIdentifiers
import XPC

/// Shows a Chromium page's frames and passes input back to the engine.
///
/// The engine draws each page into a ring of shared GPU surfaces. This view only swaps which surface
/// its layer shows, so a frame costs one layer update and no copy in Plume. Keyboard text goes
/// through AppKit's input system first, so dead keys, input methods and the emoji picker work.
final class ChromiumView: NSView, NSTextInputClient, NSDraggingSource, ShieldedPage {
    weak var gestureOwner: PageNavigation?
    // SwiftUI already sizes the CEF surface to the unobscured area.
    var leadingInset: CGFloat = 0
    var resumesInput = false

    var shielded = false {
        didSet {
            guard shielded != oldValue else { return }
            setAccessibilityElement(!shielded)
            if shielded {
                releaseInput()
            } else if resumesInput {
                resumeInput()
            }
        }
    }

    /// Sends one input or state message for this page.
    var send: (String, (inout XPCDictionary) -> Void) -> Void = { _, _ in }
    /// Marks potential edits without treating modifier keys or browser shortcuts as typing.
    var onTyping: (() -> Void)?
    /// Asks the engine to find the focused login, or to read it as the person submits it.
    var onLogin: ((_ kind: String) -> Void)?
    /// Runs when the first frame of a page is on screen.
    var onFirstFrame: (() -> Void)?
    /// Opens Plume's menu for a right click, with what the engine reported.
    var onMenu: ((ChromiumMenu) -> Void)?

    private let viewport = CALayer()
    private let page = CALayer()
    private let popup = CALayer()
    private var surfaces = [IOSurfaceRef?](repeating: nil, count: ChromiumMessage.surfaceSlots)
    private var popupSurfaces = [IOSurfaceRef?](repeating: nil, count: ChromiumMessage.surfaceSlots)
    private var sentSize = CGSize.zero
    private var sentScale = 0.0
    private var sentRate = 0
    private var sentVisible: Bool?
    private var sentCovered = false
    /// Takes the Escape key before the website while the page fills the display.
    var onEscape: (() -> Void)?
    private var marked = ""
    private var handlingKey = false
    private var inserted: String?
    private var composition = NSRect.zero
    private var scrollRemainder = CGPoint.zero
    private var tracking: NSTrackingArea?
    private var cursor = NSCursor.arrow
    /// The buttons the page believes are held.
    private var pressed: Set<Int64> = []
    /// Whether the page was told that the pointer left it.
    private var left = false
    /// The picture of an item dragged inside the page, clipped by the page's own edges.
    private let dragged = CALayer()
    private var dragSpot = CGPoint.zero
    private var dragOrigin: CGPoint?
    private var acceptsDrop = false
    /// What another app would receive, while the page's own item is held.
    private var held: ChromiumDragItem?
    /// Whether macOS carries the item, because the pointer left the page.
    private var exporting = false
    /// Whether an item that macOS carries was dropped back on this page.
    private var returned = false
    /// Whether the page may receive something from another app now.
    var canReceiveFiles: (() -> Bool)?
    /// Receives a drop and its position, in document points.
    var onDrop: ((ChromiumDrop, CGPoint) -> Void)?

    /// Creates an empty page surface.
    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        for item in [page, popup] {
            item.anchorPoint = .zero
            item.contentsGravity = .topLeft
            item.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "hidden": NSNull()]
        }
        popup.isHidden = true
        dragged.isHidden = true
        registerForDraggedTypes(ChromiumDrop.types)
        setAccessibilityElement(true)
        setAccessibilityIdentifier("chromiumDocument")
        setAccessibilityRole(.group)
        setAccessibilityLabel(String(localized: "Web page"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    /// The window showing this page.
    ///
    /// AppKit declares `NSView.window` as an unowned reference, valid while the view is in a window,
    /// which is the only time Plume reads it.
    var host: NSWindow? { unsafe window }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { !shielded }

    private let gesture = PagePinchSession()
    private var anchor: CGPoint?
    /// Maps Chromium's unscaled document points to the visible page, including menus and text input.
    private(set) var presentation = CGAffineTransform.identity

    /// Maps dedicated plus, shifted equals and numeric keypad keys to the same steps as the menu.
    /// - Parameters:
    ///   - characters: The AppKit characters ignoring modifiers.
    ///   - flags: Keyboard modifiers on this event.
    /// - Returns: A zoom direction or reset, or nil for unrelated input.
    static func zoomCommand(_ characters: String?, _ flags: NSEvent.ModifierFlags) -> Int? {
        let keys = flags.intersection([.command, .option, .shift, .control])
        if (keys == .command || keys == [.command, .shift]), characters == "+" || characters == "=" { return 1 }
        guard keys == .command else { return nil }
        return characters == "-" ? -1 : characters == "0" ? 0 : nil
    }

    private var acceptsZoom: Bool {
        guard !shielded, !isHiddenOrHasHiddenAncestor, let owner = gestureOwner else { return false }
        return !owner.passive && !owner.previewOnly && !owner.isLoading && !owner.showingScripts
            && owner.failure == nil && owner.exitWebsite == nil && owner.panels.question == nil
            && owner.panels.popup == nil && !owner.video.presenting
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        gesture.cancel()
        gestureOwner?.pull.cancel()
        super.viewWillMove(toWindow: newWindow)
    }

    override func magnify(with event: NSEvent) {
        guard let host, host.isKeyWindow, event.window === host else {
            gesture.cancel()
            return
        }
        pinch(event.magnification, phase: event.phase, at: convert(event.locationInWindow, from: nil))
    }

    /// Magnifies the shared frame around the original contact without reflowing the page.
    /// - Parameters:
    ///   - delta: AppKit's additive magnification.
    ///   - phase: The phase of the current contact.
    ///   - point: A location in flipped view coordinates.
    func pinch(_ delta: CGFloat, phase: NSEvent.Phase, at point: CGPoint) {
        if phase.contains(.began) { anchor = bounds.contains(point) ? point : nil }
        guard acceptsZoom, let focus = anchor, delta.isFinite else {
            anchor = nil
            gesture.cancel()
            return
        }
        defer { if !phase.isDisjoint(with: [.ended, .cancelled]) { anchor = nil } }
        let scale = presentation.a
        guard let value = gesture.update(delta, phase: phase, in: self, scale: scale), value != scale else { return }
        let document = focus.applying(presentation.inverted())
        present(value, x: focus.x - document.x * value, y: focus.y - document.y * value)
    }

    private func present(_ scale: CGFloat, x: CGFloat, y: CGFloat) {
        let tx = min(0, max(bounds.width * (1 - scale), x))
        let ty = min(0, max(bounds.height * (1 - scale), y))
        let transform = CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: tx, ty: ty)
        guard transform != presentation else { return }
        presentation = transform
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        viewport.setAffineTransform(transform)
        CATransaction.commit()
    }

    /// Pans the enlarged frame first, then returns the remaining wheel motion in document points.
    /// - Parameter delta: Wheel motion measured in view points.
    /// - Returns: The motion still available to the web page.
    func pan(_ delta: CGPoint) -> CGPoint {
        let old = presentation
        guard !old.isIdentity else { return delta }
        let x = old.tx + delta.x
        let y = old.ty + delta.y
        present(old.a, x: x, y: y)
        return CGPoint(x: (x - presentation.tx) / old.a, y: (y - presentation.ty) / old.a)
    }

    /// Removes temporary trackpad zoom without changing the site's layout preference.
    func resetPinch() {
        gesture.cancel()
        anchor = nil
        scrollRemainder = .zero
        present(1, x: 0, y: 0)
    }

    /// Whether the page can answer a key press now, so shortcuts may go to it first.
    var takesKeys: (() -> Bool)?
    /// Receives a shortcut the page didn’t use.
    ///
    /// Without it, the app handles the key press again.
    var onUnusedShortcut: ((NSEvent) -> Void)?
    /// Shortcuts the page is looking at, oldest first.
    private var offered: [(id: Int64, event: NSEvent, deadline: ContinuousClock.Instant)] = []
    private var lastOffer: Int64 = 0
    /// The shortcut on its way to the page, until its key message carries it.
    private var offering: Int64?
    /// Whether the app is handling a shortcut the page returned.
    private var returning = false

    /// Shows the page a shortcut before the browser’s own menus, as Safari does.
    ///
    /// A meeting site can mute with Command-D. If the page does nothing with the keys, they come back to
    /// ``unused(_:)``.
    private func offer(_ event: NSEvent) {
        lastOffer += 1
        if offered.count == 8 { offered.removeFirst() }
        offered.append((lastOffer, event, .now + .seconds(2)))
        offering = lastOffer
        keyDown(with: event)
        // An input method or a login list can take the key before the page. Then the browser has it at once.
        if let id = offering {
            offering = nil
            unused(id)
        }
    }

    /// Runs the browser’s command for a shortcut the page didn’t use.
    ///
    /// The person must still be on this page, because the command would otherwise act somewhere else.
    ///
    /// - Parameter id: The number sent with the key press. Any other number does nothing.
    func unused(_ id: Int64) {
        guard let index = offered.firstIndex(where: { $0.id == id }) else { return }
        let (_, event, deadline) = offered[index]
        // The page answers in order, so it used every earlier one.
        offered.removeSubrange(...index)
        guard .now < deadline, !shielded, !isHiddenOrHasHiddenAncestor, let host, host.firstResponder === self else {
            return
        }
        if let onUnusedShortcut { return onUnusedShortcut(event) }
        guard host.isKeyWindow, event.window === host, !zoom(event) else { return }
        returning = true
        defer { returning = false }
        NSApplication.shared.sendEvent(event)
    }

    /// Changes the page’s zoom when the keys ask for it.
    private func zoom(_ event: NSEvent) -> Bool {
        guard let direction = Self.zoomCommand(event.charactersIgnoringModifiers, event.modifierFlags),
            let host, event.window === host, host.isKeyWindow, acceptsZoom, let change = gestureOwner?.changeZoom
        else { return false }
        change(direction)
        return true
    }

    /// Runs a command of an extension for these keys.
    ///
    /// Returns false to leave them to the page and the menus.
    var onExtensionKeys: ((NSEvent) -> Bool)?

    /// Whether the picture on screen may still belong to the website that was here before.
    private var awaitsSite = false
    private var clearing: Task<Void, Never>?

    /// Stops showing the previous website once the address names another one.
    ///
    /// A new site usually draws within a few frames, so its first picture replaces the old one without a blank flash.
    /// A site that draws nothing doesn’t keep another site’s picture under its own name.
    func leaveSite() {
        awaitsSite = true
        clearing?.cancel()
        clearing = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            guard let self, awaitsSite else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            page.contents = nil
            popup.contents = nil
            popup.isHidden = true
            CATransaction.commit()
        }
    }

    /// Copies what the page shows now, without Plume’s own controls around it.
    ///
    /// - Returns: Nil before the first frame of the current website, and while Plume covers the page.
    func picture() -> CGImage? {
        guard !shielded, !awaitsSite, let contents = page.contents as CFTypeRef?,
            CFGetTypeID(contents) == IOSurfaceGetTypeID(),
            let surface = surfaces.compactMap(\.self).first(where: { $0 === contents }),
            IOSurfaceLock(surface, .readOnly, nil) == 0
        else { return nil }
        defer { IOSurfaceUnlock(surface, .readOnly, nil) }
        let row = IOSurfaceGetBytesPerRow(surface)
        let height = IOSurfaceGetHeight(surface)
        // A copy, because the engine draws the next frame into the same memory.
        let data = unsafe Data(bytes: IOSurfaceGetBaseAddress(surface), count: row * height)
        guard let provider = CGDataProvider(data: data as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB)
        else { return nil }
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue).union(.byteOrder32Little)
        return unsafe CGImage(
            width: IOSurfaceGetWidth(surface), height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: row, space: space, bitmapInfo: info, provider: provider, decode: nil,
            shouldInterpolate: false, intent: .defaultIntent)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard !shielded, !returning else { return super.performKeyEquivalent(with: event) }
        if let host, event.window === host, host.isKeyWindow, onExtensionKeys?(event) == true { return true }
        if BrowserKeys.reserved(event, loading: gestureOwner?.isLoading == true) {
            _ = NSApplication.shared.mainMenu?.performKeyEquivalent(with: event)
            return true
        }
        if event.type == .keyDown, event.modifierFlags.contains(.command), host?.firstResponder === self,
            !isHiddenOrHasHiddenAncestor, takesKeys?() == true
        {
            offer(event)
            return true
        }
        return zoom(event) || super.performKeyEquivalent(with: event)
    }
    override var wantsUpdateLayer: Bool { true }

    override func makeBackingLayer() -> CALayer {
        let root = CALayer()
        root.isGeometryFlipped = true
        root.masksToBounds = true
        viewport.anchorPoint = .zero
        viewport.position = .zero
        viewport.addSublayer(page)
        viewport.addSublayer(popup)
        viewport.addSublayer(dragged)
        root.addSublayer(viewport)
        return root
    }

    // MARK: Assistive apps

    /// Reads the page for assistive apps, only after one looks inside.
    private(set) lazy var reader = PageReader(view: self) { [weak self] on in
        self?.send(ChromiumMessage.outline) { $0["value"] = on }
    }

    /// How many of Chromium's pixels make one point.
    var pageScale: CGFloat { max(1, sentScale) }

    /// Whether the page has the keyboard in the active window.
    var isFocused: Bool { host.map { $0.isKeyWindow && $0.firstResponder === self } ?? false }

    /// Decides about assistive apps for a page that isn’t a tab, such as an extension’s popup.
    var allowsAssistance: (() -> Bool)?

    /// Whether an assistive app may click or scroll the page now.
    var acceptsAssistance: Bool {
        guard !shielded, !isHiddenOrHasHiddenAncestor else { return false }
        if let allowsAssistance { return host?.attachedSheet == nil && allowsAssistance() }
        guard let owner = gestureOwner else { return false }
        return !owner.passive && !owner.previewOnly && owner.failure == nil && owner.panels.question == nil
            && owner.panels.popup == nil
    }

    override func accessibilityChildren() -> [Any]? {
        guard !shielded else { return [] }
        reader.start()
        return reader.page.map { [$0] } ?? []
    }

    override func accessibilitySharedFocusElements() -> [Any]? {
        guard isFocused, !shielded else { return nil }
        return reader.focused.map { [$0] }
    }

    /// Scrolls the page as a trackpad would.
    ///
    /// - Parameter distance: How far its contents move, in points.
    func scrollPage(by distance: CGPoint) {
        guard acceptsAssistance else { return }
        let middle = CGPoint(x: bounds.midX, y: bounds.midY).applying(presentation.inverted())
        send(ChromiumMessage.mouse) {
            $0["kind"] = "wheel"
            $0["x"] = Double(middle.x)
            $0["y"] = Double(middle.y)
            $0["dx"] = Double(distance.x.rounded())
            $0["dy"] = Double(distance.y.rounded())
            // Exact points instead of wheel steps.
            $0["modifiers"] = UInt64(1 << 14)
        }
    }

    /// Clicks the page for an assistive app.
    ///
    /// - Parameters:
    ///   - spot: Where, in this view's points.
    ///   - secondary: Whether to use the other button, which opens a menu.
    func click(at spot: CGPoint, secondary: Bool) {
        guard acceptsAssistance, bounds.contains(spot), let host else { return }
        host.makeFirstResponder(self)
        let place = spot.applying(presentation.inverted())
        for kind in ["move", "down", "up"] {
            send(ChromiumMessage.mouse) {
                $0["kind"] = kind
                $0["x"] = Double(place.x)
                $0["y"] = Double(place.y)
                $0["button"] = Int64(secondary ? 2 : 0)
                $0["clicks"] = Int64(1)
                $0["modifiers"] = UInt64(kind == "down" ? (secondary ? 1 << 6 : 1 << 4) : 0)
            }
        }
    }

    // MARK: Frames

    /// Shows a frame the engine finished drawing.
    ///
    /// - Parameters:
    ///   - message: A frame or popup message.
    ///   - popupFrame: Whether it belongs to a drop-down list rather than the page.
    func show(_ message: ChromiumEvent, popupFrame: Bool) {
        if popupFrame, message.flag("show") == false {
            popup.isHidden = true
            popup.contents = nil
            popupSurfaces = popupSurfaces.map { _ in nil }
            return
        }
        guard let slot = message.integer("slot", in: 0...Int64(ChromiumMessage.surfaceSlots - 1)),
            let width = message.integer("width", in: 1...Int64(ChromiumMessage.viewPoints * 4)),
            let height = message.integer("height", in: 1...Int64(ChromiumMessage.viewPoints * 4)),
            let scale = message.number("scale", in: 1...ChromiumMessage.maximumScale)
        else { return }
        let index = Int(slot)
        guard width <= 16_384, height <= 16_384, width * height <= 36_000_000,
            let surface = message.surface ?? (popupFrame ? popupSurfaces[index] : surfaces[index]),
            IOSurfaceGetWidth(surface) == Int(width), IOSurfaceGetHeight(surface) == Int(height),
            IOSurfaceGetPlaneCount(surface) == 0, IOSurfaceGetPixelFormat(surface) == 0x4247_5241,
            IOSurfaceGetBytesPerElement(surface) == 4
        else { return }
        let row = IOSurfaceGetBytesPerRow(surface)
        let bytes = IOSurfaceGetAllocSize(surface)
        guard row >= Int(width) * 4, row <= Int(width) * 4 + 4096,
            bytes >= row * Int(height), bytes <= 160 * 1024 * 1024
        else { return }
        if message.surface != nil {
            if popupFrame { popupSurfaces[index] = surface } else { surfaces[index] = surface }
        }
        let target = popupFrame ? popup : page
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        target.contents = surface
        target.contentsScale = scale
        let size = CGSize(width: CGFloat(width) / scale, height: CGFloat(height) / scale)
        if popupFrame {
            let bound = Double(ChromiumMessage.viewPoints)
            let x = message.number("x", in: -bound...bound) ?? 0
            let y = message.number("y", in: -bound...bound) ?? 0
            popup.frame = CGRect(origin: CGPoint(x: x, y: y), size: size)
            popup.isHidden = false
        } else {
            page.frame = CGRect(origin: .zero, size: size)
        }
        CATransaction.commit()
        if !popupFrame { awaitsSite = false }
        if !popupFrame, page.opacity < 1 { page.opacity = 1 }
        if !popupFrame, let first = onFirstFrame {
            onFirstFrame = nil
            first()
        }
    }

    #if DEBUG
        /// The surface on screen, so a test can read what the person sees.
        var shownSurface: IOSurfaceRef? {
            guard let contents = page.contents as CFTypeRef?, CFGetTypeID(contents) == IOSurfaceGetTypeID() else {
                return nil
            }
            return surfaces.compactMap(\.self).first { $0 === contents }
        }
    #endif

    /// Drops every surface after the engine ended or the page closed.
    func clear() {
        reader.stop()
        resetPinch()
        gestureOwner = nil
        page.contents = nil
        page.opacity = 1
        popup.contents = nil
        popup.isHidden = true
        surfaces = surfaces.map { _ in nil }
        popupSurfaces = popupSurfaces.map { _ in nil }
        marked = ""
        sentSize = .zero
        sentScale = 0
        sentVisible = nil
        sentCovered = false
        awaitsSite = false
        clearing?.cancel()
        clearing = nil
        pressed = []
        offered = []
    }

    /// Changes the pointer the page asked for.
    ///
    /// - Parameter pointer: The native pointer for the element under the mouse.
    func setCursor(_ pointer: NSCursor) {
        cursor = pointer
        // A question or one of Plume’s cards owns the pointer. A page’s picture could fake it somewhere else.
        guard !shielded, !left else { return }
        host?.invalidateCursorRects(for: self)
        if let window = host, window.isKeyWindow, let point = window.mouseLocationOutsideOfEventStream as NSPoint?,
            bounds.contains(convert(point, from: nil))
        {
            cursor.set()
        }
    }

    /// Records where the page's text insertion point is, for the input method window.
    ///
    /// - Parameter rect: The composition's first character box, in view points.
    func setComposition(_ rect: NSRect) {
        composition = rect
    }

    /// Decodes a small picture from the engine.
    ///
    /// - Parameters:
    ///   - message: A message with straight rows of premultiplied BGRA pixels.
    ///   - side: The most pixels accepted on each side.
    /// - Returns: The image and its pixels per point, or nil when it is missing or malformed.
    private static func picture(_ message: ChromiumEvent, side: Int64) -> (image: CGImage, scale: Double)? {
        guard let pixels = message.pixels, let width = message.integer("width", in: 1...side),
            let height = message.integer("height", in: 1...side), pixels.count == Int(width * height * 4),
            let scale = message.number("scale", in: 0.5...ChromiumMessage.maximumScale),
            let provider = CGDataProvider(data: pixels as CFData),
            let image = unsafe CGImage(
                width: Int(width), height: Int(height), bitsPerComponent: 8, bitsPerPixel: 32,
                bytesPerRow: Int(width) * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(
                    rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        return (image, scale)
    }

    /// Builds a website's own pointer, refusing sizes that could cover Plume's controls.
    ///
    /// - Parameter message: A cursor message.
    /// - Returns: The pointer, or nil for a standard one or a malformed image.
    static func cursor(_ message: ChromiumEvent) -> NSCursor? {
        guard let (image, scale) = picture(message, side: Int64(ChromiumMessage.cursorPixels)),
            Double(max(image.width, image.height)) / scale <= 128,
            let x = message.integer("x", in: 0...Int64(image.width - 1)),
            let y = message.integer("y", in: 0...Int64(image.height - 1))
        else { return nil }
        let size = NSSize(width: Double(image.width) / scale, height: Double(image.height) / scale)
        return NSCursor(
            image: NSImage(cgImage: image, size: size),
            hotSpot: NSPoint(x: Double(x) / scale, y: Double(y) / scale))
    }

    /// Finds the native pointer for a standard Chromium one.
    ///
    /// - Parameter type: A Chromium cursor number.
    /// - Returns: The closest macOS pointer, or the arrow.
    static func cursor(_ type: Int64) -> NSCursor {
        // Chromium's cursor numbers, from cef_cursor_type_t.
        switch type {
        case 1: .crosshair
        case 2: .pointingHand
        case 3: .iBeam
        case 6: .frameResize(position: .right, directions: .all)
        case 7: .frameResize(position: .top, directions: .all)
        case 8: .frameResize(position: .topRight, directions: .all)
        case 9: .frameResize(position: .topLeft, directions: .all)
        case 10: .frameResize(position: .bottom, directions: .all)
        case 11: .frameResize(position: .bottomRight, directions: .all)
        case 12: .frameResize(position: .bottomLeft, directions: .all)
        case 13: .frameResize(position: .left, directions: .all)
        case 14, 19: .rowResize
        case 15, 18: .columnResize
        case 16: .frameResize(position: .topRight, directions: .all)
        case 17: .frameResize(position: .topLeft, directions: .all)
        case 30: .iBeamCursorForVerticalLayout
        case 33: .dragLink
        case 35, 38: .operationNotAllowed
        case 36: .dragCopy
        case 39: .zoomIn
        case 40: .zoomOut
        case 41: .openHand
        case 42: .closedHand
        default: .arrow
        }
    }

    // MARK: Size and visibility

    override func layout() {
        super.layout()
        present(presentation.a, x: presentation.tx, y: presentation.ty)
        reportSize()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        reportSize()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        reportSize()
        reportVisibility()
        followWindow()
    }

    override func viewDidHide() {
        super.viewDidHide()
        reportVisibility()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        reportVisibility()
    }

    private func reportSize() {
        guard let window = host else { return }
        let size = bounds.size
        let scale = window.backingScaleFactor
        // Match the display, as Safari and Chrome do when scrolling, but save energy when the person asks.
        let rate =
            ProcessInfo.processInfo.isLowPowerModeEnabled
            ? 60 : min(max(window.screen?.maximumFramesPerSecond ?? 60, 60), ChromiumMessage.maximumRate)
        guard size.width >= 1, size.height >= 1, size.width <= CGFloat(ChromiumMessage.viewPoints),
            size.height <= CGFloat(ChromiumMessage.viewPoints),
            size != sentSize || scale != sentScale || rate != sentRate
        else { return }
        sentRate = rate
        sentSize = size
        sentScale = scale
        send(ChromiumMessage.resize) {
            $0["width"] = Int64(size.width.rounded())
            $0["height"] = Int64(size.height.rounded())
            $0["scale"] = Double(scale)
            $0["rate"] = Int64(rate)
        }
    }

    private func reportVisibility() {
        let visible = host != nil && !isHiddenOrHasHiddenAncestor
        guard visible != sentVisible else { return }
        sentVisible = visible
        send(ChromiumMessage.visible) { $0["value"] = visible }
    }

    /// Watches the current window only.
    ///
    /// A window macOS has never shown isn't covered, so its first frame can be ready when it appears.
    private func followWindow() {
        let center = NotificationCenter.default
        center.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        center.removeObserver(self, name: NSWindow.didChangeScreenNotification, object: nil)
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            center.removeObserver(self, name: name, object: nil)
        }
        cover(false)
        guardKeyboard()
        guard let window = host else { return }
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            center.addObserver(self, selector: #selector(guardKeyboard), name: name, object: window)
        }
        center.addObserver(
            self, selector: #selector(occlusionChanged), name: NSWindow.didChangeOcclusionStateNotification,
            object: window)
        center.addObserver(
            self, selector: #selector(screenChanged), name: NSWindow.didChangeScreenNotification, object: window)
    }

    @objc private func screenChanged() {
        reportSize()
    }

    @objc private func occlusionChanged() {
        guard let window = host else { return }
        // Low Power Mode may have changed since the window was last seen.
        reportSize()
        cover(!window.occlusionState.contains(.visible))
    }

    /// Stops drawing while nobody can see the window, as when it is minimized, hidden or behind others.
    ///
    /// The page stays open. Sound, calls, questions and downloads continue, unlike in a hidden tab.
    ///
    /// - Parameter covered: Whether macOS reports that no part of the window is visible.
    func cover(_ covered: Bool) {
        guard covered != sentCovered else { return }
        sentCovered = covered
        send(ChromiumMessage.covered) { $0["value"] = covered }
    }

    /// Fades the picture of a page that no longer answers, and forgets what assistive apps knew about it.
    func awaitPage() {
        reader.forgetPage()
        page.opacity = 0.4
    }

    /// Tells a page that Chromium has just made what is true now.
    ///
    /// The view can keep the keyboard and its readers while the page behind it is replaced. Only the present state is
    /// repeated, never what was typed or clicked before.
    func renewPage() {
        if hasKeyboard { send(ChromiumMessage.focus) { $0["value"] = true } }
        if sentCovered { send(ChromiumMessage.covered) { $0["value"] = true } }
        reader.renew()
    }

    // MARK: Focus

    /// Whether the person is typing into a password field of the page.
    var typesSecret = false {
        didSet { if typesSecret != oldValue { guardKeyboard() } }
    }
    private var hasKeyboard = false
    private var securesKeyboard = false

    /// Keeps other programs from reading the keyboard while a password is typed, as the Mac’s own fields do.
    ///
    /// macOS counts these calls, so each start gets exactly one end.
    @objc private func guardKeyboard() {
        let needed = typesSecret && hasKeyboard && host?.isKeyWindow == true
        guard needed != securesKeyboard else { return }
        securesKeyboard = needed
        _ = needed ? EnableSecureEventInput() : DisableSecureEventInput()
    }

    isolated deinit {
        if securesKeyboard { _ = DisableSecureEventInput() }
    }

    override func becomeFirstResponder() -> Bool {
        guard !shielded else { return false }
        send(ChromiumMessage.focus) { $0["value"] = true }
        hasKeyboard = true
        guardKeyboard()
        return true
    }

    override func resignFirstResponder() -> Bool {
        send(ChromiumMessage.focus) { $0["value"] = false }
        hasKeyboard = false
        guardKeyboard()
        if !marked.isEmpty {
            marked = ""
            send(ChromiumMessage.ime) { $0["kind"] = "finish" }
        }
        return true
    }

    // MARK: Mouse

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: shielded || left ? .arrow : cursor)
    }

    /// Ends everything the person was doing in the page when a native question covers it.
    private func releaseInput() {
        for button in pressed {
            send(ChromiumMessage.mouse) {
                $0["kind"] = "up"
                $0["x"] = -1.0
                $0["y"] = -1.0
                $0["button"] = button
                $0["clicks"] = Int64(1)
                $0["modifiers"] = UInt64(0)
            }
        }
        pressed = []
        offered = []
        leavePage()
        if let window = host, window.firstResponder === self { window.makeFirstResponder(nil) }
    }

    /// Tells the page that the pointer is gone and shows the Mac’s own arrow.
    private func leavePage() {
        guard !left else { return }
        left = true
        send(ChromiumMessage.mouse) {
            $0["kind"] = "leave"
            $0["x"] = -1.0
            $0["y"] = -1.0
            $0["modifiers"] = UInt64(0)
        }
        host?.invalidateCursorRects(for: self)
        if let host, host.isKeyWindow, bounds.contains(convert(host.mouseLocationOutsideOfEventStream, from: nil)) {
            NSCursor.arrow.set()
        }
    }

    /// Whether one of Plume’s cards lies between the pointer and the page.
    ///
    /// Tracking areas report the pointer even under other views. Most of the time there is no card and nothing to test.
    private func isUnderCard(_ event: NSEvent) -> Bool {
        guard let owner = gestureOwner,
            owner.login.field != nil || owner.login.draft != nil || owner.playback.site != nil,
            let content = host?.contentView, let frame = unsafe content.superview,
            let top = content.hitTest(frame.convert(event.locationInWindow, from: nil))
        else { return false }
        return top !== self
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard !shielded else { return }
        host?.makeFirstResponder(self)
        gestureOwner?.login.hide()
        onLogin?("collect")
        click(event, button: 0, up: false)
    }

    override func mouseUp(with event: NSEvent) {
        guard !shielded else { return }
        click(event, button: 0, up: true)
        onLogin?("find")
    }
    override func rightMouseDown(with event: NSEvent) {
        guard !shielded else { return }
        host?.makeFirstResponder(self)
        click(event, button: 2, up: false)
    }

    override func rightMouseUp(with event: NSEvent) { click(event, button: 2, up: true) }
    override func otherMouseDown(with event: NSEvent) { click(event, button: 1, up: false) }
    override func otherMouseUp(with event: NSEvent) { click(event, button: 1, up: true) }
    override func mouseMoved(with event: NSEvent) { move(event, leaving: false) }
    override func mouseDragged(with event: NSEvent) { move(event, leaving: false) }
    override func rightMouseDragged(with event: NSEvent) { move(event, leaving: false) }
    override func otherMouseDragged(with event: NSEvent) { move(event, leaving: false) }
    override func mouseEntered(with event: NSEvent) { move(event, leaving: false) }
    override func mouseExited(with event: NSEvent) { move(event, leaving: true) }

    override func menu(for event: NSEvent) -> NSMenu? { nil }

    private func point(_ event: NSEvent) -> CGPoint {
        convert(event.locationInWindow, from: nil).applying(presentation.inverted())
    }

    private func click(_ event: NSEvent, button: Int64, up: Bool) {
        guard !shielded else { return }
        if up { pressed.remove(button) } else { pressed.insert(button) }
        let location = point(event)
        let flags = Self.modifiers(event) | Self.buttons()
        send(ChromiumMessage.mouse) {
            $0["kind"] = up ? "up" : "down"
            $0["x"] = Double(location.x)
            $0["y"] = Double(location.y)
            $0["button"] = button
            $0["clicks"] = Int64(min(max(event.clickCount, 1), 3))
            $0["modifiers"] = flags
        }
    }

    // MARK: Dragging

    /// Follows an item the page started dragging, or records whether the page takes what is over it.
    ///
    /// - Parameter message: A drag message from the engine.
    func drag(_ message: ChromiumEvent) {
        switch message.string("kind", limit: 16) {
        case "allowed":
            acceptsDrop = message.flag("value") == true
            if dragOrigin != nil { setCursor(acceptsDrop ? .closedHand : .operationNotAllowed) }
        case "start":
            guard let host else { return }
            let location = convert(host.mouseLocationOutsideOfEventStream, from: nil)
                .applying(presentation.inverted())
            acceptsDrop = false
            held = ChromiumDragItem(message)
            dragOrigin = location
            dragSpot = CGPoint(
                x: message.number("x", in: -4096...4096) ?? 0, y: message.number("y", in: -4096...4096) ?? 0)
            setCursor(.closedHand)
            guard let (image, scale) = Self.picture(message, side: 2048) else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            dragged.removeAllAnimations()
            dragged.contents = image
            dragged.contentsScale = scale
            dragged.anchorPoint = .zero
            dragged.bounds.size = CGSize(width: Double(image.width) / scale, height: Double(image.height) / scale)
            dragged.opacity = 0.85
            dragged.isHidden = false
            CATransaction.commit()
            followDrag(location)
        case "end":
            endDrag(delivered: message.flag("value") == true)
        default: break
        }
    }

    private func followDrag(_ location: CGPoint) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dragged.position = CGPoint(x: location.x - dragSpot.x, y: location.y - dragSpot.y)
        CATransaction.commit()
    }

    /// Removes the picture, first returning a refused item to its place as macOS does.
    private func endDrag(delivered: Bool) {
        guard let origin = dragOrigin else { return }
        dragOrigin = nil
        held = nil
        setCursor(.arrow)
        guard !delivered, !dragged.isHidden, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            dragged.isHidden = true
            dragged.contents = nil
            return
        }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.22)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        CATransaction.setCompletionBlock { [weak self] in
            // Another drag can start before this one settles.
            guard let self, dragOrigin == nil else { return }
            dragged.isHidden = true
            dragged.contents = nil
        }
        dragged.position = CGPoint(x: origin.x - dragSpot.x, y: origin.y - dragSpot.y)
        dragged.opacity = 0
        CATransaction.commit()
    }

    /// Lets macOS carry the item once the pointer leaves the page.
    ///
    /// Inside the page the engine keeps control, so a card or row moves as smoothly as before.
    private func export(_ event: NSEvent, from location: CGPoint) {
        guard !exporting, dragOrigin != nil, !shielded, event.type == .leftMouseDragged, let held, !held.isEmpty,
            !bounds.contains(convert(event.locationInWindow, from: nil))
        else { return }
        let item = NSDraggingItem(pasteboardWriter: held.writer())
        let visible = CGRect(
            origin: CGPoint(x: location.x - dragSpot.x, y: location.y - dragSpot.y), size: dragged.bounds.size)
        let picture = dragged.contents.map { contents in
            // The layer only ever holds the picture made for this drag.
            NSImage(cgImage: unsafe unsafeDowncast(contents as AnyObject, to: CGImage.self), size: visible.size)
        }
        let empty = CGRect(origin: location, size: CGSize(width: 1, height: 1))
        item.setDraggingFrame(picture == nil ? empty : visible.applying(presentation), contents: picture)
        exporting = true
        returned = false
        dragged.isHidden = true
        let session = beginDraggingSession(with: [item], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail =
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    func draggingSession(
        _ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation { [.copy, .link, .generic] }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        exporting = false
        held = nil
        dragOrigin = nil
        dragged.contents = nil
        setCursor(.arrow)
        guard !returned else { return }
        send(ChromiumMessage.drag) {
            $0["kind"] = "out"
            $0["value"] = !operation.isEmpty
        }
    }

    /// Whether macOS brought this page's own item back over it.
    private func isOwn(_ sender: any NSDraggingInfo) -> Bool {
        exporting && sender.draggingSource as? ChromiumView === self
    }

    /// Passes the pointer on while macOS holds the mouse during a drag.
    private func steer(_ kind: String, _ location: CGPoint) {
        guard dragOrigin != nil else { return }
        send(ChromiumMessage.mouse) {
            $0["kind"] = kind
            $0["x"] = Double(location.x)
            $0["y"] = Double(location.y)
            $0["button"] = Int64(0)
            $0["clicks"] = Int64(1)
            // Chromium's flag for a held left button.
            $0["modifiers"] = UInt64(kind == "up" ? 0 : 1 << 4)
        }
    }

    private func above(_ sender: any NSDraggingInfo) -> ChromiumDrop? {
        guard !sender.draggingSourceOperationMask.isDisjoint(with: [.copy, .link, .generic]), !shielded,
            canReceiveFiles?() == true
        else { return nil }
        return ChromiumDrop(sender.draggingPasteboard)
    }

    /// The first operation both sides allow, or none if the page refuses.
    private func operation(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard acceptsDrop else { return [] }
        return [.copy, .link, .generic].first { sender.draggingSourceOperationMask.contains($0) } ?? []
    }

    private func place(_ sender: any NSDraggingInfo) -> CGPoint {
        convert(sender.draggingLocation, from: nil).applying(presentation.inverted())
    }

    private func sendDrag(_ kind: String, _ sender: any NSDraggingInfo, _ item: ChromiumDrop? = nil) {
        let location = place(sender)
        send(ChromiumMessage.drag) {
            $0["kind"] = kind
            $0["x"] = max(0, Double(location.x))
            $0["y"] = max(0, Double(location.y))
            switch item {
            case .files(let files): $0["count"] = Int64(files.count)
            case .promises(let files): $0["count"] = Int64(files.count)
            case .words(let link, _, let text):
                $0["link"] = link != nil
                $0["plain"] = text != nil
            case nil: break
            }
        }
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        acceptsDrop = false
        if isOwn(sender) {
            steer("move", place(sender))
            return []
        }
        guard let item = above(sender) else { return [] }
        sendDrag("enter", sender, item)
        return []
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        if isOwn(sender) { steer("move", place(sender)) } else { sendDrag("over", sender) }
        return operation(sender)
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        acceptsDrop = false
        if exporting { return steer("move", CGPoint(x: -1, y: -1)) }
        send(ChromiumMessage.drag) { $0["kind"] = "exit" }
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        if isOwn(sender) {
            guard acceptsDrop else { return false }
            returned = true
            steer("up", place(sender))
            return true
        }
        guard acceptsDrop, let item = above(sender), let onDrop else {
            draggingExited(sender)
            return false
        }
        acceptsDrop = false
        onDrop(item, place(sender))
        return true
    }

    private func move(_ event: NSEvent, leaving: Bool) {
        guard !shielded else { return }
        let location = point(event)
        if dragOrigin != nil {
            followDrag(location)
        } else if pressed.isEmpty, isUnderCard(event) {
            return leavePage()
        }
        if left {
            left = false
            setCursor(cursor)
        }
        let flags = Self.modifiers(event) | Self.buttons()
        send(ChromiumMessage.mouse) {
            $0["kind"] = leaving ? "leave" : "move"
            $0["x"] = Double(location.x)
            $0["y"] = Double(location.y)
            $0["modifiers"] = flags
        }
        export(event, from: location)
    }

    /// Asks the page whether it stands at its top, with the place under the pointer and the number of the question.
    var onPull: ((CGPoint, Int) -> Void)?

    override func scrollWheel(with event: NSEvent) {
        guard !shielded else { return }
        if let pull = gestureOwner?.pull {
            if !acceptsPull || !presentation.isIdentity {
                pull.cancel()
            } else if let question = pull.follow(event) {
                onPull?(point(event), question)
            }
        }
        gestureOwner?.login.hide()
        let precise = event.hasPreciseScrollingDeltas
        // Line-based wheels report lines; Chromium's Mac wheel step is 40 points a line.
        let factor: CGFloat = precise ? 1 : 40
        let motion = pan(CGPoint(x: event.scrollingDeltaX * factor, y: event.scrollingDeltaY * factor))
        let dx = motion.x + scrollRemainder.x
        let dy = motion.y + scrollRemainder.y
        let whole = CGPoint(x: dx.rounded(.towardZero), y: dy.rounded(.towardZero))
        scrollRemainder = CGPoint(x: dx - whole.x, y: dy - whole.y)
        guard whole != .zero else { return }
        let location = point(event)
        let flags = Self.modifiers(event) | (precise ? 1 << 14 : 0)
        send(ChromiumMessage.mouse) {
            $0["kind"] = "wheel"
            $0["x"] = Double(location.x)
            $0["y"] = Double(location.y)
            $0["dx"] = Double(whole.x)
            $0["dy"] = Double(whole.y)
            $0["modifiers"] = flags
        }
    }

    private static func buttons() -> UInt64 {
        let pressed = NSEvent.pressedMouseButtons
        var flags: UInt64 = 0
        if pressed & 1 != 0 { flags |= 1 << 4 }
        if pressed & 4 != 0 { flags |= 1 << 5 }
        if pressed & 2 != 0 { flags |= 1 << 6 }
        return flags
    }

    private static func modifiers(_ event: NSEvent) -> UInt64 {
        let flags = event.modifierFlags
        var result: UInt64 = 0
        if flags.contains(.capsLock) { result |= 1 << 0 }
        if flags.contains(.shift) { result |= 1 << 1 }
        if flags.contains(.control) { result |= 1 << 2 }
        if flags.contains(.option) { result |= 1 << 3 }
        if flags.contains(.command) { result |= 1 << 7 }
        if flags.contains(.numericPad) { result |= 1 << 9 }
        if event.type == .keyDown, event.isARepeat { result |= 1 << 13 }
        return result
    }

    // MARK: Keyboard

    /// Uses the arrow keys and Return for login suggestions, as in Mac text fields.
    ///
    /// - Parameter event: The key before the page sees it.
    /// - Returns: False when the key belongs to the page.
    private func picksLogin(_ event: NSEvent) -> Bool {
        let plain = marked.isEmpty && event.modifierFlags.isDisjoint(with: [.command, .control, .option, .shift])
        let submits = plain && (event.keyCode == 36 || event.keyCode == 76)
        if let login = gestureOwner?.login, login.field != nil {
            if plain, event.keyCode == 125 || event.keyCode == 126 {
                login.move(event.keyCode == 125 ? 1 : -1)
                return true
            }
            if submits, login.confirm() { return true }
            login.hide()
        }
        if submits { onLogin?("collect") }
        return false
    }

    override func keyDown(with event: NSEvent) {
        guard !shielded else { return }
        guard !returning else { return }
        // Option alone never reaches the key equivalents above.
        if event.modifierFlags.contains(.option), !event.isARepeat, onExtensionKeys?(event) == true { return }
        if event.keyCode == 53, let onEscape { return onEscape() }
        if picksLogin(event) { return }
        if offering == nil { onTyping?() }
        let wasComposing = !marked.isEmpty
        handlingKey = true
        inserted = nil
        interpretKeyEvents([event])
        handlingKey = false
        let text = inserted ?? ""
        inserted = nil
        if !wasComposing, marked.isEmpty, text.utf16.count <= 1 {
            key(event, kind: "down")
            // The keypad's Clear key has no character.
            if !(event.modifierFlags.contains(.numericPad) && event.keyCode == 71) {
                key(event, kind: "char", character: text.utf16.first)
            }
        } else if !text.isEmpty {
            send(ChromiumMessage.ime) {
                $0["kind"] = "commit"
                $0["text"] = text
            }
        }
    }

    override func keyUp(with event: NSEvent) {
        guard !shielded else { return }
        key(event, kind: "up")
    }

    override func flagsChanged(with event: NSEvent) {
        let flag: NSEvent.ModifierFlags? =
            switch event.keyCode {
            case 56, 60: .shift
            case 59, 62: .control
            case 58, 61: .option
            case 54, 55: .command
            case 57: .capsLock
            default: nil
            }
        guard let flag, !shielded else { return }
        key(event, kind: event.modifierFlags.contains(flag) ? "rawdown" : "up", modifierKey: true)
    }

    private func key(_ event: NSEvent, kind: String, character: UInt16? = nil, modifierKey: Bool = false) {
        let code = Int64(event.keyCode)
        let flags = Self.modifiers(event)
        let typed = modifierKey ? 0 : character ?? event.characters?.utf16.first ?? 0
        let plain = modifierKey ? 0 : event.charactersIgnoringModifiers?.utf16.first ?? 0
        let shortcut = kind == "down" ? offering : nil
        if shortcut != nil { offering = nil }
        send(ChromiumMessage.key) {
            if let shortcut { $0["id"] = shortcut }
            $0["kind"] = kind
            $0["code"] = code
            $0["character"] = UInt64(typed)
            $0["unmodified"] = UInt64(plain)
            $0["modifiers"] = flags
        }
    }

    // MARK: Editing commands from the menu bar

    @IBAction func copy(_ sender: Any?) { edit("copy") }
    @IBAction func cut(_ sender: Any?) { edit("cut") }
    @IBAction func paste(_ sender: Any?) { edit("paste") }
    @IBAction func pasteAsPlainText(_ sender: Any?) { edit("pasteAndMatchStyle") }
    @IBAction override func selectAll(_ sender: Any?) { edit("selectAll") }
    @IBAction func delete(_ sender: Any?) { edit("delete") }
    @IBAction func undo(_ sender: Any?) { edit("undo") }
    @IBAction func redo(_ sender: Any?) { edit("redo") }

    /// Replaces or learns the misspelled word under the last secondary click.
    ///
    /// - Parameters:
    ///   - command: The engine's `respell` or `learn` command.
    ///   - word: The correction, or the word to learn.
    func respell(_ command: String, _ word: String) {
        guard !shielded else { return }
        send(ChromiumMessage.edit) {
            $0["command"] = command
            $0["word"] = word
        }
    }

    private func edit(_ command: String) {
        guard !shielded else { return }
        send(ChromiumMessage.edit) { $0["command"] = command }
    }

    override func doCommand(by selector: Selector) {
        // Chromium handles arrows, deletion and Return from the key event itself.
    }

    // MARK: NSTextInputClient

    func insertText(_ string: Any, replacementRange: NSRange) {
        guard !shielded else { return }
        let text = (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
        if offering == nil { onTyping?() }
        let wasComposing = !marked.isEmpty
        marked = ""
        if handlingKey {
            inserted = (inserted ?? "") + text
            return
        }
        guard !text.isEmpty || wasComposing else { return }
        send(ChromiumMessage.ime) {
            $0["kind"] = "commit"
            $0["text"] = text
        }
    }

    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        let text = (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
        guard !shielded, text.utf8.count <= ChromiumMessage.text else { return }
        marked = text
        if text.isEmpty {
            send(ChromiumMessage.ime) { $0["kind"] = "cancel" }
            return
        }
        let length = text.utf16.count
        let from = min(selectedRange.location, length)
        let to = min(from + selectedRange.length, length)
        send(ChromiumMessage.ime) {
            $0["kind"] = "set"
            $0["text"] = text
            $0["selectionFrom"] = Int64(from)
            $0["selectionTo"] = Int64(to)
        }
    }

    func unmarkText() {
        guard !marked.isEmpty else { return }
        marked = ""
        send(ChromiumMessage.ime) { $0["kind"] = "finish" }
    }

    func selectedRange() -> NSRange {
        NSRange(location: marked.isEmpty ? NSNotFound : marked.utf16.count, length: 0)
    }

    func markedRange() -> NSRange {
        marked.isEmpty ? NSRange(location: NSNotFound, length: 0) : NSRange(location: 0, length: marked.utf16.count)
    }

    func hasMarkedText() -> Bool { !marked.isEmpty }

    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? {
        nil
    }

    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [.underlineStyle] }

    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        guard let window = host else { return .zero }
        let box = composition == .zero ? NSRect(x: 0, y: 0, width: 1, height: 16) : composition
        return window.convertToScreen(convert(box.applying(presentation), to: nil))
    }

    func characterIndex(for point: NSPoint) -> Int { NSNotFound }
}
