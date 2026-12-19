import SwiftUI

/// Connects a single verified link request to the tab that supplied it.
struct PeekPresentation: ViewModifier {
    /// The source tab list.
    let tabs: TabsModel
    /// Whether another native interaction has priority.
    let blocked: Bool
    /// Whether to skip the movement to and from the link.
    let still: Bool
    @State private var model: PeekModel?
    @State private var presented = false
    @State private var leaving = false
    @Environment(\.plumeTheme) private var theme
    @Environment(\.documentInset) private var inset

    func body(content: Content) -> some View {
        let source = tabs.current?.navigation
        let link = source?.peek
        content
            .allowsHitTesting(link == nil)
            .accessibilityHidden(true, isEnabled: link != nil)
            .overlay {
                if let model, let source, link?.id == model.link.id, !blocked {
                    GeometryReader { bounds in
                        let point = model.link.point
                        let width = bounds.size.width
                        let height = bounds.size.height
                        let x = (width + inset) * point.x - inset
                        ZStack {
                            theme.shade.opacity(presented ? 1 : 0)
                                .contentShape(Rectangle())
                                .onTapGesture { finish(model, from: source) }
                                .accessibilityHidden(true)
                            PeekView(model: model, dismiss: { finish(model, from: source) }) { address in
                                Button("Open in tab") { finish(model, from: source, keep: address) }
                                    .buttonStyle(.glassProminent)
                                    .disabled(tabs.session.tabs.count >= 1000)
                                    .accessibilityIdentifier("keepPeek")
                            }
                            .frame(
                                width: max(1, min(Theme.column, width - 2 * Theme.margin)),
                                height: max(1, height - 2 * Theme.header)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius))
                            .shadow(color: theme.shadow, radius: Theme.outer, y: Theme.inset)
                            .scaleEffect(still || presented ? 1 : 0.08)
                            .offset(
                                x: still || presented ? 0 : x - width / 2,
                                y: still || presented ? 0 : (point.y - 0.5) * height
                            )
                            .opacity(presented ? 1 : 0)
                            .allowsHitTesting(presented && !leaving)
                        }
                    }
                    .onAppear { withAnimation(still ? nil : .smooth(duration: Theme.slide)) { presented = true } }
                }
            }
            .onChange(of: link?.id, initial: true) {
                reset()
                guard let link, let source else { return }
                guard !blocked, source.canPreview, tabs.current?.relinquishInput() == true else {
                    source.peek = nil
                    return
                }
                model = Self.make(
                    link, scripts: source.scripts, proxy: source.proxyController, spaceID: source.proxySpaceID)
            }
            #if DEBUG
                .task(id: model?.id) {
                    guard let model, let source, CommandLine.arguments.contains("-preview-peek-motion") else { return }
                    do { try await Task.sleep(for: .seconds(2)) } catch { return }
                    if self.model === model { finish(model, from: source) }
                }
            #endif
            .onChange(of: blocked) { if blocked { source?.peek = nil; reset() } }
            .onDisappear {
                source?.peek = nil; reset()
            }
    }

    /// Creates a separate preview store with an optional local fixture in Debug.
    ///
    /// - Parameters:
    ///   - link: The checked destination and source point.
    ///   - scripts: The applicable script restrictions.
    ///   - proxy: Optional shared proxy controller enforcing fail-closed rules.
    ///   - spaceID: Owning space identifier.
    /// - Returns: A page whose state ends when the preview closes.
    static func make(
        _ link: PreviewLink, scripts: ScriptPolicy?, proxy: ProxyController? = nil, spaceID: UUID? = nil
    ) -> PeekModel {
        #if DEBUG
            if CommandLine.arguments.contains("-preview-peek") || CommandLine.arguments.contains("-preview-mini") {
                let storage = WebKitStorage()
                if let proxy { storage.proxy = WebKitProxyBridge(controller: proxy, spaceID: spaceID) }
                let engine = WebKitPage(
                    storage: storage, restoration: PageRestoration(address: link.address),
                    simulated: UITestOptions.stars)
                return PeekModel(link: link, scripts: scripts, proxy: proxy, spaceID: spaceID, engine: engine)
            }
        #endif
        return PeekModel(link: link, scripts: scripts, proxy: proxy, spaceID: spaceID)
    }

    private func reset() {
        model?.close()
        model = nil
        presented = false
        leaving = false
    }

    private func finish(_ item: PeekModel, from source: PageNavigation, keep: WebAddress? = nil) {
        guard !leaving, !item.closed, model === item else { return }
        guard keep == nil || keep == item.destination else { return }
        leaving = true
        withAnimation(still ? nil : .smooth(duration: Theme.fade), completionCriteria: .removed) {
            presented = false
        } completion: {
            guard model === item, source.peek?.id == item.link.id else { return }
            let accepted = item.destination
            source.peek = nil
            reset()
            if let keep, accepted == keep { tabs.openChild(keep, from: source) }
        }
    }
}
