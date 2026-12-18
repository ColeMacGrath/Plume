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

    private var pins: Int { model.pinCount }
    private var index: Int {
        let rows = model.session.tabs
        if rows.indices.contains(offset), rows[offset].id == original.id { return offset }
        return rows.firstIndex { $0.id == original.id } ?? offset
    }

    @Environment(\.plumeTheme) private var theme
    @GestureState private var drag: CGFloat?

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
        let caption = badge.title ?? tab.address?.authority ?? String(localized: "Offline article")
        let name = name(for: tab.state, caption: caption)
        Button {
            model.select(tab.id)
        } label: {
            HStack(spacing: Theme.gap) {
                TabIcon(badge: badge, site: tab.address?.authority)
                    .grayscale(closed ? 1 : 0)
                    .opacity(closed ? theme.inactiveOpacity : 1)
                Text(verbatim: caption)
                    .font(Theme.body.weight(selected ? .semibold : closed ? .regular : .medium))
                    .foregroundStyle(closed ? theme.inactive : theme.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .padding(.leading, tab.parent == nil || tab.pinned ? 0 : Theme.indent)
            .frame(height: Theme.row)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Text("Tab \(position + 1), \(name)"))
        .accessibilityIdentifier("tab-\(position + 1)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(Text(verbatim: tab.address?.authority ?? ""))
        .simultaneousGesture(
            DragGesture(minimumDistance: Theme.gap)
                .updating($drag) { value, state, _ in state = value.translation.height }
                .onEnded { place($0.translation.height) }
        )
        .contextMenu {
            if let address = tab.address { Text(verbatim: address.authority) }
            if tab.pinned {
                Button("Unpin tab") { model.togglePin(tab.id) }
            } else {
                Button("Pin tab") { model.togglePin(tab.id) }
            }
            if !closed { Button("Close tab") { model.close(tab.id) } }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, Theme.gap)
        .background(
            selected ? theme.selected : .clear,
            in: RoundedRectangle(cornerRadius: Theme.gap)
        )
        .overlay {
            if let drag {
                Rectangle().fill(theme.accent).frame(height: Theme.hair)
                    .offset(y: drag).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .transition(.opacity)
    }

    private func place(_ delta: CGFloat) {
        let rows = model.session.tabs
        let position = index
        guard rows.indices.contains(position), rows[position].id == original.id else { return }
        let tab = rows[position]
        let gap = Theme.rule + Theme.inset * 2
        let center = (CGFloat(position) + 0.5) * Theme.row + (tab.pinned ? 0 : gap) + delta
        guard center >= -Theme.row, center <= CGFloat(rows.count + 1) * Theme.row + gap else { return }
        let pinned = center < CGFloat(pins) * Theme.row + gap / 2
        let insertion = Int(((center - (pinned ? 0 : gap)) / Theme.row).rounded())
        let start = pinned ? 0 : pins
        let end = pinned ? pins : rows.count
        let slot = min(max(start, insertion), end)
        if tab.pinned == pinned && (slot == position || slot == position + 1) { return }
        model.move(tab.id, before: slot < end ? rows[slot].id : nil, pinned: pinned)
    }
}

#if DEBUG
    #Preview { TabList(model: TabsModel.preview(long: true)) }
#endif
