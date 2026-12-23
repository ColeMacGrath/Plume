import SwiftUI

/// The sidebar’s trailing edge, which a pointer, the keyboard or VoiceOver can move.
///
/// It stays in place while the panel beside it changes size, because a gesture ends when its view goes away.
struct SidebarEdge: View {
    /// The size on screen.
    let size: SidebarSize
    /// Whether the edge belongs to the panel over the page.
    let floating: Bool
    /// The full sidebar’s width.
    let width: SidebarWidth
    /// Receives the edge’s proposed distance from the window’s leading side.
    let drag: (CGFloat) -> Void
    /// Ends a drag, also when the system cancels it.
    let finish: () -> Void
    /// Changes between the full sidebar and the rail.
    let flip: () -> Void
    /// Moves the edge with the keyboard, by a signed distance.
    let nudge: (CGFloat) -> Void
    @GestureState private var dragging = false
    @State private var origin: CGFloat?
    @State private var hovering = false
    @FocusState private var focused: Bool
    @Environment(\.plumeTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var still

    private var edge: CGFloat { floating ? width.live + Theme.inset : size.column(full: width.live) }

    private var value: Text {
        switch floating ? .full : size {
        case .full: Text("\(Int(width.live)) points")
        case .rail: Text("Icons only")
        case .hidden: Text("Hidden")
        }
    }

    /// Turns a change from assistive technology into one step in its direction.
    private var position: Binding<CGFloat> {
        Binding {
            size == .hidden && !floating ? 0 : edge
        } set: { next in
            if next != edge { nudge(next < edge ? -Theme.widthStep : Theme.widthStep) }
        }
    }

    var body: some View {
        let edge = edge
        let marked = hovering || dragging || focused
        let present = size != .hidden || floating
        Rectangle().fill(.clear)
            .overlay(alignment: .trailing) {
                Capsule().fill(theme.ink)
                    .frame(width: Theme.grip.width, height: Theme.grip.height)
                    .scaleEffect(y: dragging && !still ? 1.25 : 1)
                    .animation(still ? nil : .spring(duration: Theme.snap, bounce: 0.3), value: dragging)
                    .opacity(marked ? 1 : 0)
                    // A pointer that only crosses the edge leaves no trace.
                    .animation(still ? nil : .smooth(duration: Theme.fade).delay(marked ? 0.12 : 0), value: marked)
            }
            .accessibilityHidden(true)
            .overlay {
                // A view of its own, because an empty representation is a nameless element as large as the window.
                if present {
                    Color.clear.accessibilityRepresentation {
                        Slider(value: position, in: 0...Theme.sidebarRange.upperBound) { Text("Sidebar width") }
                            .accessibilityValue(value)
                            .accessibilityIdentifier("sidebarEdge")
                    }
                }
            }
            .contentShape(Rectangle())
            .frame(width: Theme.handle)
            .pointerStyle(.columnResize)
            .onHover { hovering = $0 }
            .gesture(
                DragGesture(minimumDistance: Theme.compact, coordinateSpace: .global)
                    .updating($dragging) { _, state, _ in state = true }
                    .onChanged { sample in
                        let start = origin ?? edge
                        if origin == nil { origin = start }
                        drag(start + sample.translation.width)
                    }
            )
            .simultaneousGesture(TapGesture(count: 2).onEnded { if !floating { flip() } })
            .onChange(of: dragging) {
                guard !dragging else { return }
                origin = nil
                finish()
            }
            .focusable(present, interactions: .activate)
            .focused($focused)
            .focusEffectDisabled()
            .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
                nudge(press.key == .leftArrow ? -Theme.widthStep : Theme.widthStep)
                return .handled
            }
            // Without a sidebar the page keeps its whole edge, except during the drag that hid it.
            .allowsHitTesting(present || dragging)
            // The header above it moves the window.
            .padding(.top, Theme.header)
            // Padding would stretch the handle’s accessibility area across the tabs.
            .offset(x: max(0, edge - Theme.handle))
    }
}

#if DEBUG
    #Preview {
        SidebarEdge(
            size: .full, floating: false, width: SidebarWidth(), drag: { _ in }, finish: {}, flip: {},
            nudge: { _ in })
    }
#endif
