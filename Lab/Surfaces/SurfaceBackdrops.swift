import AppKit
import SwiftUI

/// Wraps an AppKit visual effect view with behind-window blending for comparing standard materials.
struct VisualEffectBackdrop: NSViewRepresentable {
    /// The AppKit material to display.
    let material: NSVisualEffectView.Material

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        if view.material != material { view.material = material }
        if view.blendingMode != .behindWindow { view.blendingMode = .behindWindow }
        if view.state != .active { view.state = .active }
    }
}

/// Content inside an AppKit glass effect view, for comparing Liquid Glass styles.
///
/// AppKit only promises to draw the view's `contentView` inside the glass. So the content goes there, and not on top.
struct AppKitGlassSurface<Content: View>: NSViewRepresentable {
    /// The Liquid Glass style (regular or clear).
    let style: NSGlassEffectView.Style
    /// The optional tint applied to the glass.
    let tintColor: NSColor?
    /// Corner curvature in points.
    let cornerRadius: CGFloat
    /// What lies inside the glass.
    @ViewBuilder let content: Content

    func makeNSView(context: Context) -> NSGlassEffectView {
        let view = NSGlassEffectView()
        view.style = style
        view.tintColor = tintColor
        view.cornerRadius = cornerRadius
        let host = NSHostingView(rootView: content)
        // The glass has the size SwiftUI gives it. The content fills it, and never asks for another one.
        host.sizingOptions = []
        host.setAccessibilityLabel("Glass preview")
        view.contentView = host
        return view
    }

    func updateNSView(_ view: NSGlassEffectView, context: Context) {
        (view.contentView as? NSHostingView<Content>)?.rootView = content
        if view.style != style { view.style = style }
        if view.tintColor != tintColor { view.tintColor = tintColor }
        if view.cornerRadius != cornerRadius { view.cornerRadius = cornerRadius }
    }
}

/// Configures Lab's window transparency and hosts the optional behind-window sample wallpaper window.
///
/// Sample wallpapers live in a separate child `NSWindow` ordered directly behind Lab so `.behindWindow` materials blend against a real
/// WindowServer backdrop instead of switching to `.withinWindow`.
struct WindowTransparencyBridge: NSViewRepresentable {
    /// Which backdrop is shown behind Lab.
    let backdrop: SurfaceBackdrop
    /// Whether dark mode is active.
    let isDark: Bool
    /// Whether Reduce Transparency is active.
    let reduceTransparency: Bool

    func makeNSView(context: Context) -> TransparencyObserverView {
        let view = TransparencyObserverView()
        view.update(backdrop: backdrop, isDark: isDark, reduceTransparency: reduceTransparency)
        return view
    }

    func updateNSView(_ view: TransparencyObserverView, context: Context) {
        view.update(backdrop: backdrop, isDark: isDark, reduceTransparency: reduceTransparency)
    }

    static func dismantleNSView(_ nsView: TransparencyObserverView, coordinator: ()) {
        nsView.restore()
    }
}

/// Lightweight view that configures its host window's transparency and behind-window wallpaper child window.
final class TransparencyObserverView: NSView {
    private var backdrop: SurfaceBackdrop = .busy
    private var isDark = true
    private var reduceTransparency = false
    private weak var configuredWindow: NSWindow?
    private var backdropWindow: NSWindow?
    private var backdropHost: NSHostingView<SurfaceWallpaperView>?
    private var resizeObserver: NSObjectProtocol?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // `NSView.window` is `unowned(unsafe)` in AppKit; only read on the main actor here.
        if let attached = unsafe window {
            configuredWindow = attached
            installResizeObserver(for: attached)
            apply()
        }
    }

    /// Updates the desired backdrop, appearance, and transparency state on the host window.
    func update(backdrop: SurfaceBackdrop, isDark: Bool, reduceTransparency: Bool) {
        self.backdrop = backdrop
        self.isDark = isDark
        self.reduceTransparency = reduceTransparency
        apply()
    }

    /// Restores the host window to opaque and removes any behind-window wallpaper child window.
    func restore() {
        removeResizeObserver()
        detachBackdropWindow()
        guard let target = configuredWindow else { return }
        target.isOpaque = true
        target.backgroundColor = .windowBackgroundColor
        target.invalidateShadow()
    }

    private func apply() {
        // `NSView.window` is `unowned(unsafe)` in AppKit; only read on the main actor here.
        guard let target = (unsafe window) ?? configuredWindow else { return }
        if reduceTransparency {
            detachBackdropWindow()
            target.isOpaque = true
            target.backgroundColor = .windowBackgroundColor
            target.invalidateShadow()
            return
        }

        target.isOpaque = false
        target.backgroundColor = .clear
        target.invalidateShadow()

        if backdrop == .desktop {
            detachBackdropWindow()
        } else {
            ensureBackdropWindow(behind: target)
        }
    }

    private func ensureBackdropWindow(behind parent: NSWindow) {
        let content = SurfaceWallpaperView(backdrop: backdrop, isDark: isDark)
        if let child = backdropWindow, let host = backdropHost {
            host.rootView = content
            if child.frame != parent.frame {
                child.setFrame(parent.frame, display: true)
            }
            if child.parent !== parent {
                parent.addChildWindow(child, ordered: .below)
            }
            return
        }

        let child = NSWindow(
            contentRect: parent.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false)
        child.setAccessibilityLabel("Sample wallpaper")
        child.isOpaque = true
        child.backgroundColor = .black
        child.hasShadow = false
        child.ignoresMouseEvents = true
        child.isReleasedWhenClosed = false
        child.collectionBehavior = [.ignoresCycle]
        let host = NSHostingView(rootView: content)
        host.setAccessibilityLabel("Wallpaper behind the samples")
        host.frame = NSRect(origin: .zero, size: parent.frame.size)
        host.autoresizingMask = [.width, .height]
        child.contentView = host
        parent.addChildWindow(child, ordered: .below)
        backdropWindow = child
        backdropHost = host
    }

    private func detachBackdropWindow() {
        guard let child = backdropWindow else { return }
        if let parent = child.parent {
            parent.removeChildWindow(child)
        }
        child.orderOut(nil)
        child.close()
        backdropWindow = nil
        backdropHost = nil
    }

    private func installResizeObserver(for window: NSWindow) {
        removeResizeObserver()
        resizeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResizeNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let parent = self.configuredWindow, let child = self.backdropWindow else { return }
                child.setFrame(parent.frame, display: true)
            }
        }
    }

    private func removeResizeObserver() {
        if let resizeObserver {
            NotificationCenter.default.removeObserver(resizeObserver)
            self.resizeObserver = nil
        }
    }
}

/// Renders one of the three test wallpapers (busy, very bright, very dark) or stays clear for the real desktop.
struct SurfaceWallpaperView: View {
    /// Which backdrop to show.
    let backdrop: SurfaceBackdrop
    /// Whether the window is in dark mode.
    let isDark: Bool

    var body: some View {
        switch backdrop {
        case .desktop:
            Color.clear
        case .busy:
            BusyWallpaper(isDark: isDark)
        case .bright:
            BrightWallpaper()
        case .dark:
            DarkWallpaper()
        }
    }
}

/// Rich silk folds with high-contrast edges matching `Design/01` (dark) and `Design/02` (light).
private struct BusyWallpaper: View {
    let isDark: Bool

    private static let meshPoints: [SIMD2<Float>] = [
        [0, 0], [0.5, 0], [1, 0],
        [0, 0.5], [0.48, 0.52], [1, 0.5],
        [0, 1], [0.5, 1], [1, 1],
    ]

    private static let darkColors: [Color] = [
        Color(red: 0.02, green: 0.08, blue: 0.11), Color(red: 0.05, green: 0.25, blue: 0.31),
        Color(red: 0.58, green: 0.32, blue: 0.24),
        Color(red: 0.04, green: 0.15, blue: 0.21), Color(red: 0.06, green: 0.32, blue: 0.38),
        Color(red: 0.08, green: 0.38, blue: 0.42),
        Color(red: 0.01, green: 0.05, blue: 0.09), Color(red: 0.60, green: 0.36, blue: 0.27),
        Color(red: 0.14, green: 0.42, blue: 0.44),
    ]

    private static let lightColors: [Color] = [
        Color(red: 0.82, green: 0.92, blue: 0.94), Color(red: 0.64, green: 0.84, blue: 0.88),
        Color(red: 0.98, green: 0.78, blue: 0.68),
        Color(red: 0.78, green: 0.90, blue: 0.92), Color(red: 0.70, green: 0.87, blue: 0.90),
        Color(red: 0.95, green: 0.83, blue: 0.75),
        Color(red: 0.92, green: 0.96, blue: 0.96), Color(red: 0.97, green: 0.80, blue: 0.72),
        Color(red: 0.68, green: 0.86, blue: 0.88),
    ]

    var body: some View {
        ZStack {
            MeshGradient(
                width: 3, height: 3, points: Self.meshPoints, colors: isDark ? Self.darkColors : Self.lightColors)
            // Crisp diagonal ribbons make behind-window blur strength differences immediately visible across options.
            Canvas { context, size in
                let ribbon = Path { path in
                    path.move(to: CGPoint(x: size.width * 0.08, y: size.height * 0.14))
                    path.addCurve(
                        to: CGPoint(x: size.width * 0.92, y: size.height * 0.82),
                        control1: CGPoint(x: size.width * 0.45, y: size.height * 0.05),
                        control2: CGPoint(x: size.width * 0.55, y: size.height * 0.92))
                }
                context.stroke(
                    ribbon,
                    with: .color(
                        isDark ? Color(red: 0.35, green: 0.78, blue: 0.80).opacity(0.45) : Color.white.opacity(0.65)),
                    lineWidth: 28)
                let accent = Path { path in
                    path.move(to: CGPoint(x: size.width * 0.15, y: size.height * 0.88))
                    path.addCurve(
                        to: CGPoint(x: size.width * 0.88, y: size.height * 0.12),
                        control1: CGPoint(x: size.width * 0.38, y: size.height * 0.55),
                        control2: CGPoint(x: size.width * 0.68, y: size.height * 0.42))
                }
                context.stroke(
                    accent,
                    with: .color(
                        isDark
                            ? Color(red: 0.92, green: 0.56, blue: 0.40).opacity(0.50)
                            : Color(red: 0.88, green: 0.62, blue: 0.48).opacity(0.55)),
                    lineWidth: 16)
            }
        }
    }
}

/// Very bright high-key wallpaper to stress-test dark and light text contrast.
private struct BrightWallpaper: View {
    private static let meshPoints: [SIMD2<Float>] = [
        [0, 0], [0.5, 0], [1, 0],
        [0, 0.5], [0.5, 0.5], [1, 0.5],
        [0, 1], [0.5, 1], [1, 1],
    ]

    private static let colors: [Color] = [
        Color(red: 0.98, green: 0.99, blue: 1.00), Color(red: 0.94, green: 0.97, blue: 0.99),
        Color(red: 1.00, green: 0.97, blue: 0.90),
        Color(red: 0.95, green: 0.98, blue: 0.99), Color(red: 1.00, green: 1.00, blue: 0.98),
        Color(red: 0.99, green: 0.95, blue: 0.88),
        Color(red: 0.93, green: 0.96, blue: 0.98), Color(red: 0.98, green: 0.96, blue: 0.93),
        Color(red: 0.96, green: 0.98, blue: 0.99),
    ]

    var body: some View {
        ZStack {
            MeshGradient(width: 3, height: 3, points: Self.meshPoints, colors: Self.colors)
            Canvas { context, size in
                for step in stride(from: 0.0, to: size.width, by: 56) {
                    let rect = CGRect(x: step, y: 0, width: 10, height: size.height)
                    context.fill(Path(rect), with: .color(Color(red: 0.82, green: 0.88, blue: 0.92).opacity(0.35)))
                }
            }
        }
    }
}

/// Very dark midnight wallpaper with sharp luminous streaks to stress-test edge bleed and contrast.
private struct DarkWallpaper: View {
    private static let meshPoints: [SIMD2<Float>] = [
        [0, 0], [0.5, 0], [1, 0],
        [0, 0.5], [0.5, 0.5], [1, 0.5],
        [0, 1], [0.5, 1], [1, 1],
    ]

    private static let colors: [Color] = [
        Color(red: 0.01, green: 0.02, blue: 0.04), Color(red: 0.02, green: 0.04, blue: 0.08),
        Color(red: 0.05, green: 0.03, blue: 0.06),
        Color(red: 0.02, green: 0.05, blue: 0.08), Color(red: 0.03, green: 0.07, blue: 0.11),
        Color(red: 0.06, green: 0.04, blue: 0.05),
        Color(red: 0.01, green: 0.01, blue: 0.02), Color(red: 0.03, green: 0.03, blue: 0.05),
        Color(red: 0.02, green: 0.05, blue: 0.07),
    ]

    var body: some View {
        ZStack {
            MeshGradient(width: 3, height: 3, points: Self.meshPoints, colors: Self.colors)
            Canvas { context, size in
                let streak1 = Path { path in
                    path.move(to: CGPoint(x: 0, y: size.height * 0.28))
                    path.addLine(to: CGPoint(x: size.width, y: size.height * 0.58))
                }
                context.stroke(
                    streak1, with: .color(Color(red: 0.15, green: 0.85, blue: 0.95).opacity(0.60)), lineWidth: 6)
                let streak2 = Path { path in
                    path.move(to: CGPoint(x: 0, y: size.height * 0.72))
                    path.addLine(to: CGPoint(x: size.width, y: size.height * 0.36))
                }
                context.stroke(
                    streak2, with: .color(Color(red: 1.00, green: 0.58, blue: 0.22).opacity(0.55)), lineWidth: 5)
            }
        }
    }
}

/// Puts content on one of the sidebar options.
///
/// Both kinds of Liquid Glass hold their content. The others lie behind it.
struct SidebarSurface<Content: View>: View {
    /// Which public API option to render.
    let option: SidebarSurfaceOption
    /// Whether dark mode is active.
    let isDark: Bool
    /// Whether to apply the page-color tint.
    let showPageTint: Bool
    /// Whether Reduce Transparency is active.
    let reduceTransparency: Bool
    /// Corner radius in points.
    let cornerRadius: CGFloat
    /// What lies on the surface.
    @ViewBuilder let content: Content

    var body: some View {
        if option == .appKitGlass && !reduceTransparency {
            AppKitGlassSurface(
                style: .regular, tintColor: SurfacePalette.sidebarNSTint(dark: isDark, showPageTint: showPageTint),
                cornerRadius: cornerRadius
            ) { content }
        } else {
            content
                .background {
                    SidebarSurfaceBackground(
                        option: option, isDark: isDark, showPageTint: showPageTint,
                        reduceTransparency: reduceTransparency, cornerRadius: cornerRadius)
                }
                .glassEffect(
                    !reduceTransparency && option == .swiftUIGlass
                        ? .regular.tint(SurfacePalette.sidebarGlassTint(dark: isDark, showPageTint: showPageTint))
                        : .identity,
                    in: .rect(cornerRadius: cornerRadius))
        }
    }
}

/// Puts content on one of the start page options.
///
/// Both kinds of Liquid Glass hold their content. The others lie behind it.
struct StartPageSurface<Content: View>: View {
    /// Which public API option to render.
    let option: StartPageSurfaceOption
    /// Whether dark mode is active.
    let isDark: Bool
    /// Whether Reduce Transparency is active.
    let reduceTransparency: Bool
    /// Corner radius in points.
    let cornerRadius: CGFloat
    /// What lies on the surface.
    @ViewBuilder let content: Content

    @Environment(\.usesReadableTint) private var usesReadableTint

    var body: some View {
        if option == .appKitGlassClear && !reduceTransparency {
            AppKitGlassSurface(
                style: .clear, tintColor: SurfacePalette.startPageNSTint(dark: isDark, readable: usesReadableTint),
                cornerRadius: cornerRadius
            ) { content }
        } else {
            content
                .background {
                    StartPageSurfaceBackground(
                        option: option, isDark: isDark, reduceTransparency: reduceTransparency,
                        cornerRadius: cornerRadius)
                }
                .glassEffect(
                    !reduceTransparency && option == .swiftUIGlassClear
                        ? .clear.tint(SurfacePalette.startPageTint(dark: isDark, readable: usesReadableTint))
                        : .identity,
                    in: .rect(cornerRadius: cornerRadius))
        }
    }
}

/// Draws the background for sidebar options other than Liquid Glass, which ``SidebarSurface`` applies to the content itself.
struct SidebarSurfaceBackground: View {
    /// Which public API option to render.
    let option: SidebarSurfaceOption
    /// Whether dark mode is active.
    let isDark: Bool
    /// Whether to apply the `#1F7F86` page-color tint from `Design/07` and `08`.
    let showPageTint: Bool
    /// Whether Reduce Transparency is active.
    let reduceTransparency: Bool
    /// Corner radius in points.
    let cornerRadius: CGFloat

    var body: some View {
        ZStack {
            if reduceTransparency {
                SurfacePalette.solidSidebar(dark: isDark)
                if showPageTint { SurfacePalette.pageTint(dark: isDark) }
            } else {
                switch option {
                case .hudWindow:
                    VisualEffectBackdrop(material: .hudWindow)
                    SurfacePalette.sidebarTint(dark: isDark)
                    if showPageTint { SurfacePalette.pageTint(dark: isDark) }
                case .sidebar:
                    VisualEffectBackdrop(material: .sidebar)
                    SurfacePalette.sidebarTint(dark: isDark)
                    if showPageTint { SurfacePalette.pageTint(dark: isDark) }
                case .underWindow:
                    VisualEffectBackdrop(material: .underWindowBackground)
                    SurfacePalette.sidebarTint(dark: isDark)
                    if showPageTint { SurfacePalette.pageTint(dark: isDark) }
                case .appKitGlass, .swiftUIGlass:
                    Color.clear
                case .swiftUIMaterial:
                    Rectangle().fill(.regularMaterial)
                    SurfacePalette.sidebarTint(dark: isDark)
                    if showPageTint { SurfacePalette.pageTint(dark: isDark) }
                }
            }
        }
        .clipShape(.rect(cornerRadius: cornerRadius))
    }
}

/// Draws the background for start-page options other than Liquid Glass, which ``StartPageSurface`` applies to the content itself.
struct StartPageSurfaceBackground: View {
    /// Which public API option to render.
    let option: StartPageSurfaceOption
    /// Whether dark mode is active.
    let isDark: Bool
    /// Whether Reduce Transparency is active.
    let reduceTransparency: Bool
    /// Corner radius in points.
    let cornerRadius: CGFloat

    @Environment(\.usesReadableTint) private var usesReadableTint

    var body: some View {
        ZStack {
            if reduceTransparency {
                SurfacePalette.solidStartPage(dark: isDark)
            } else {
                switch option {
                case .tintOnly:
                    SurfacePalette.startPageTint(dark: isDark, readable: usesReadableTint)
                case .underWindow:
                    VisualEffectBackdrop(material: .underWindowBackground)
                    SurfacePalette.startPageTint(dark: isDark, readable: usesReadableTint)
                case .fullScreenUI:
                    VisualEffectBackdrop(material: .fullScreenUI)
                    SurfacePalette.startPageTint(dark: isDark, readable: usesReadableTint)
                case .appKitGlassClear, .swiftUIGlassClear:
                    Color.clear
                case .swiftUIMaterial:
                    Rectangle().fill(.ultraThinMaterial)
                    SurfacePalette.startPageTint(dark: isDark, readable: usesReadableTint)
                }
            }
        }
        .clipShape(.rect(cornerRadius: cornerRadius))
    }
}
