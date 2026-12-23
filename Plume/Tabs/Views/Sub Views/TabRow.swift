import SwiftUI

/// A destination with a local drag gesture that never exports a site or address.
struct TabRow: View {
    /// The list receiving commands.
    let model: TabsModel
    /// The snapshot used during removal, after the row leaves the session.
    let original: Tab
    /// The separately observed label and site image.
    let badge: PageDecoration
    /// Original position used only during the removal transition.
    let offset: Int
    /// Presents the editor without selecting or waking the pin.
    let editPin: (Tab) -> Void
    /// Reports a finished click or drag, when the page can have the keyboard.
    let leave: () -> Void

    private var index: Int {
        let rows = model.session.tabs
        if rows.indices.contains(offset), rows[offset].id == original.id { return offset }
        return rows.firstIndex { $0.id == original.id } ?? offset
    }

    @Environment(\.plumeTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var still
    @GestureState private var dragging = false
    @State private var hovering = false

    private var selected: Bool { original.id == model.session.selection }
    private func name(for state: Tab.State, caption: String) -> String {
        switch state {
        case .closed: String(localized: "\(caption), Closed")
        case .asleep: String(localized: "\(caption), Asleep")
        case .open: caption
        }
    }

    var body: some View {
        let position = index
        let rows = model.session.tabs
        let tab = rows.indices.contains(position) && rows[position].id == original.id ? rows[position] : original
        let closed = tab.state == .closed
        let watching = model.watching(tab.id)
        let fallback = model.usesStartPage ? String(localized: "Start page") : String(localized: "Offline article")
        let caption =
            tab.pinCaption ?? tab.address.map { PageDecoration.caption(title: badge.title, site: $0.authority) }
            ?? badge.title ?? fallback
        let name = name(for: tab.state, caption: caption)
        let left = model.leftSide(of: tab.id)
        let call = model.call(in: tab.id)
        HStack(spacing: 0) {
            Button {
                model.select(tab.id)
                leave()
            } label: {
                HStack(spacing: Theme.gap) {
                    if tab.transient {
                        Image(systemName: tab.localFile ? "doc.richtext" : "puzzlepiece.extension")
                            .frame(width: Theme.icon, height: Theme.icon)
                            .accessibilityHidden(true)
                    } else {
                        TabIcon(
                            badge: badge, site: tab.address?.authority, pinTitle: tab.pinCaption, artwork: tab.artwork
                        )
                        .grayscale(closed ? 1 : 0)
                        .opacity(closed ? theme.inactiveOpacity : 1)
                    }
                    Text(verbatim: caption)
                        .font(Theme.body.weight(selected ? .semibold : closed ? .regular : .medium))
                        .foregroundStyle(closed ? theme.inactive : theme.ink)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                    if let left {
                        if tab.pinned {
                            Image(systemName: "pin.fill").font(.caption2).foregroundStyle(theme.muted)
                                .accessibilityHidden(true)
                        }
                        Image(systemName: left ? "rectangle.lefthalf.filled" : "rectangle.righthalf.filled")
                            .foregroundStyle(theme.accent)
                            .accessibilityHidden(true)
                    }
                    if watching {
                        Image(systemName: "bell.fill").foregroundStyle(theme.accent).accessibilityHidden(true)
                    }
                    if let call { CallDevices(call: call).foregroundStyle(theme.accent) }
                }
                .padding(.leading, left != nil || tab.parent == nil || tab.pinned ? 0 : Theme.indent)
                .frame(height: Theme.row)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(Text("Tab \(position + 1), \(name)"))
            .accessibilityIdentifier("tab-\(position + 1)")
            .accessibilityValue(Text("Tab notifications on"), isEnabled: watching)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityHint(
                Text(
                    verbatim: [
                        tab.address?.authority,
                        left.map {
                            $0 ? String(localized: "Left pane") : String(localized: "Right pane")
                        },
                    ].compactMap { $0 }.joined(separator: ", "))
            )
            .simultaneousGesture(
                DragGesture(minimumDistance: Theme.gap, coordinateSpace: .global)
                    .updating($dragging) { _, state, _ in state = true }
                    .onChanged { sample in
                        guard left == nil else { return }
                        model.lifted = LiftedTab(
                            id: tab.id, caption: caption, site: tab.address?.authority, point: sample.location)
                        model.dragRow(tab, at: sample.location)
                    }
                    .onEnded { sample in
                        if model.dropRow(tab.id, at: sample.location) { AlignmentFeedback.tap() }
                        leave()
                    }
            )
            .onChange(of: dragging) { if !dragging { cancelGuide() } }
            .onDisappear { cancelGuide() }
            .contextMenu {
                if let address = tab.address { Text(verbatim: address.authority) }
                if left == nil, !tab.transient, let selected = model.session.selection,
                    selected != tab.id, model.current != nil, model.pair == nil
                {
                    Button("Add to split view", systemImage: "rectangle.split.2x1") { model.split(with: tab.id) }
                }
                if tab.pinned {
                    if !model.isPrivate, tab.savedAddress?.url.scheme == "https" {
                        Button("Edit Pin…", systemImage: "pencil") { editPin(tab) }
                    }
                    Button("Unpin tab") { model.togglePin(tab.id) }
                } else if !tab.transient {
                    Button("Pin tab") { model.togglePin(tab.id) }
                }
                if let call {
                    if call.microphonePaused {
                        Button("Turn microphone on", systemImage: "mic.fill") { call.resumeCapture?(.microphone) }
                    }
                    if call.cameraPaused {
                        Button("Turn camera on", systemImage: "video.fill") { call.resumeCapture?(.camera) }
                    }
                    Button("End call", systemImage: "phone.down.fill") { call.endCall() }
                }
                if !closed { Button("Close tab") { model.close(tab.id) } }
            }
            if let call, let site = call.secureSite, !dragging {
                EndCallButton(call: call, site: site)
                    .accessibilityIdentifier("end-call-\(position + 1)")
                    .transition(OpacityTransition().combined(with: ScaleTransition(0.6)))
            }
            // A calling row always shows both buttons, so hovering never moves one under the pointer.
            if !closed && (hovering || call != nil) && !dragging {
                Button {
                    model.close(tab.id)
                } label: {
                    Image(systemName: "xmark")
                        .frame(width: Theme.row, height: Theme.row)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Close tab")
                .accessibilityIdentifier("close-tab-\(position + 1)")
                .help("Close tab")
                .buttonStyle(.plain)
            }
        }
        .animation(still ? nil : .smooth(duration: Theme.fade), value: call != nil)
        .buttonStyle(.plain)
        .contentShape(Rectangle())
        .background { RowTracking(hovering: $hovering).accessibilityHidden(true) }
        .onDisappear { hovering = false }
        .padding(.horizontal, Theme.gap)
        .background(
            selected ? theme.selected : left == nil ? .clear : theme.accent.opacity(0.09),
            in: RoundedRectangle(cornerRadius: Theme.gap)
        )
        .anchorPreference(key: TabHover.Target.self, value: .bounds) { bounds in
            hovering && !model.isPrivate && !dragging && !selected ? TabHover.Row(id: tab.id, bounds: bounds) : nil
        }
        .opacity(dragging && left == nil ? 0.4 : 1)
        .transition(.opacity)
    }

    private func cancelGuide() {
        model.endRowDrag(original.id)
    }
}

// SwiftUI hover events can miss rows inside the focusable, draggable scroll view.
// Track only visible bounds and never intercept a click or move.
private struct RowTracking: NSViewRepresentable {
    @Binding var hovering: Bool

    func makeNSView(context: Context) -> Surface {
        let view = Surface()
        view.addTrackingArea(
            NSTrackingArea(
                rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: view,
                userInfo: nil))
        return view
    }

    func updateNSView(_ view: Surface, context: Context) { view.hovering = $hovering }

    final class Surface: NSView {
        var hovering: Binding<Bool>?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func mouseEntered(with event: NSEvent) { hovering?.wrappedValue = true }
        override func mouseExited(with event: NSEvent) { hovering?.wrappedValue = false }
    }
}

#if DEBUG
    #Preview { TabList(model: TabsModel.preview(long: true)) }
#endif
