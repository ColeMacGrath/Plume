import SwiftUI

/// Two persistent document hosts separated by the system’s draggable divider.
struct BrowserSplit: View {
    /// The leading document.
    let first: BrowserModel?
    /// The trailing document.
    let second: BrowserModel?
    /// Which document owns the address field.
    let leading: Bool
    /// Whether a quit decision covers this window.
    let covered: Bool
    /// Whether native controls own input.
    let blocked: Bool
    /// A device question associated with the active side.
    let prompt: UUID?
    /// Moves focus to the opposite side.
    let switchSide: () -> Void
    /// Returns to a single document.
    let separate: () -> Void
    /// The proposed side of the incoming tab while the pointer is over this split.
    let proposedLeft: () -> Bool?
    /// Reports the leading edge of the native divider in window coordinates.
    let dividerMoved: (CGFloat) -> Void
    /// Retries the active destination.
    let retry: () -> Void
    /// Closes the active tab after its page stopped.
    let closeTab: () -> Void
    /// Opens the feather game from a page that can’t load.
    let play: () -> Void

    @Environment(\.plumeTheme) private var theme

    @Environment(\.accessibilityReduceMotion) private var still
    @State private var leftWidth: CGFloat = 0
    @AppStorage(SplitGap.key) private var hidesGap = false

    private func page(_ model: BrowserModel, start: Bool, active: Bool) -> some View {
        BrowserSide(
            model: model, active: active, start: start, covered: covered, blocked: blocked,
            prompt: prompt, switchSide: switchSide, separate: separate, retry: retry, closeTab: closeTab, play: play)
    }

    // Keep the native divider. The waiting document slides above both slots without changing hosts.
    private func slot(_ model: BrowserModel?, start: Bool) -> some View {
        // Keep both split items stable when the pending drop becomes a live pair.
        SplitPaneLabel(name: start ? String(localized: "Left pane") : String(localized: "Right pane"))
            .allowsHitTesting(false)
            .frame(minWidth: Theme.sidebar, idealWidth: Theme.sidebar, maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                if first != nil, second != nil, let model {
                    page(model, start: start, active: leading == start)
                        // Without a gap the second page covers the line that the system draws between both.
                        .padding(.leading, !start && hidesGap ? -Theme.rule : 0)
                }
            }
            .background { if !start { SplitSeam(hidden: hidesGap && first != nil && second != nil) } }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(start ? Text("Left pane") : Text("Right pane"))
            .accessibilityIdentifier(start ? "leftPane" : "rightPane")
    }

    private func waiting(_ model: BrowserModel) -> some View {
        let proposal = proposedLeft()
        let onLeft = proposal.map { !$0 } ?? leading
        let slide = still ? nil : Animation.spring(duration: Theme.slide, bounce: 0.04)
        return GeometryReader { area in
            let width = area.size.width
            let left = leftWidth > 0 && leftWidth < width ? leftWidth : width / 2
            let right = max(0, width - left - Theme.rule)
            let shape = RoundedRectangle(cornerRadius: Theme.cardRadius)
            ZStack(alignment: .topLeading) {
                VStack(spacing: Theme.indent) {
                    Image(systemName: "sidebar.left").font(.largeTitle).foregroundStyle(theme.accent)
                        .accessibilityHidden(true)
                    Text("Drag a tab here")
                        .font(Theme.title)
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.center)
                    Button("Ungroup", action: separate).buttonStyle(.glass).disabled(blocked)
                }
                .padding(Theme.margin)
                .frame(width: onLeft ? right : left, height: area.size.height)
                .background(theme.field)
                .overlay {
                    if proposal != nil {
                        shape.fill(theme.accent.opacity(0.08))
                            .overlay { shape.strokeBorder(theme.accent, lineWidth: Theme.hair) }
                            .padding(Theme.inset)
                    }
                }
                .offset(x: onLeft ? width - right : 0)
                .animation(slide, value: onLeft)
                page(model, start: onLeft, active: true)
                    .frame(width: onLeft ? left : right, height: area.size.height)
                    .offset(x: onLeft ? 0 : width - right)
                    .animation(slide, value: onLeft)
            }
            .frame(width: width, height: area.size.height, alignment: .topLeading)
            .clipped()
        }
    }

    var body: some View {
        HSplitView {
            slot(first, start: true)
                .onGeometryChange(for: CGRect.self) {
                    $0.frame(in: .global)
                } action: { frame in
                    leftWidth = frame.width
                    dividerMoved(frame.maxX)
                }
            slot(second, start: false)
        }
        .overlay {
            if first == nil || second == nil, let model = first ?? second {
                waiting(model)
            }
        }
        .overlay {
            if first != nil, second != nil, !blocked, !covered {
                GeometryReader { area in
                    SplitMenu(separate: separate).position(x: leftWidth, y: area.size.height / 2)
                }
            }
        }
        .background(theme.surface)
        .ignoresSafeArea(.container, edges: .top)
    }
}
