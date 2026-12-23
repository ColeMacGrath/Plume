import SwiftUI

/// The independently scrolling destinations in one space.
struct TabList: View {
    /// The available destinations and their ordering.
    let model: TabsModel
    /// Gives the keyboard back to the page after a finished click or drag.
    var leave: () -> Void = {}
    @Environment(\.plumeTheme) private var theme
    @Environment(\.tabListCovered) private var covered
    @Environment(\.accessibilityReduceMotion) private var still

    private func row(_ index: Int, in session: TabSession) -> some View {
        let tab = session.tabs[index]
        return TabRow(
            model: model, original: tab, badge: model.decoration(for: tab.id), offset: index,
            editPin: { model.editingPin = $0 }, leave: leave)
    }

    @ViewBuilder private func entry(_ index: Int?, in session: TabSession) -> some View {
        if let index {
            row(index, in: session)
        } else {
            Label("Drag a tab here", systemImage: "plus")
                .font(.callout)
                .foregroundStyle(theme.muted)
                .frame(maxWidth: .infinity, minHeight: Theme.row)
                .background(theme.field, in: RoundedRectangle(cornerRadius: Theme.gap))
                .accessibilityIdentifier("vacantSide")
        }
    }

    private func groupHeader(_ group: TabGroup) -> some View {
        HStack(spacing: Theme.compact) {
            Image(systemName: "rectangle.split.2x1").foregroundStyle(theme.accent)
                .accessibilityHidden(true)
            Text("Split view").font(.callout.weight(.semibold)).lineLimit(1)
            Spacer(minLength: 0)
            Button {
                model.swapSides(of: group.anchor)
            } label: {
                Label("Swap sides", systemImage: "arrow.left.arrow.right")
                    .frame(width: Theme.row, height: Theme.row).contentShape(Rectangle())
            }
            .help("Swap sides").accessibilityIdentifier("swapSides")
            Button {
                model.ungroup(group.anchor)
            } label: {
                Label("Ungroup", systemImage: "rectangle.on.rectangle.slash")
                    .frame(width: Theme.row, height: Theme.row).contentShape(Rectangle())
            }
            .help("Ungroup").accessibilityIdentifier("ungroupTabs")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.plain)
        .padding(.leading, Theme.gap)
        .foregroundStyle(theme.ink)
    }

    private func block(_ item: SidebarBlock, in session: TabSession) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.space)
        let drop = model.rowDrop
        let tracking = model.draggingRow
        return VStack(spacing: 0) {
            if let group = item.group {
                let left = model.leftSide(of: item.id) == true
                let active = model.session.selection.flatMap { model.groups[$0] } == group
                VStack(spacing: Theme.compact) {
                    groupHeader(group)
                    entry(left ? item.index : item.other, in: session)
                    entry(left ? item.other : item.index, in: session)
                }
                .padding(Theme.compact)
                .background(theme.field, in: shape)
                .overlay {
                    shape.strokeBorder(active ? theme.accent.opacity(0.64) : theme.divider, lineWidth: Theme.rule)
                }
                .padding(.vertical, Theme.compact)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Split view")
            } else {
                row(item.index, in: session)
            }
        }
        .overlay {
            if let drop, drop.target == item.id {
                if drop.zone == .join {
                    shape.fill(theme.accent.opacity(0.12))
                        .overlay { shape.strokeBorder(theme.accent, lineWidth: Theme.hair) }
                } else {
                    Capsule().fill(theme.accent).frame(height: Theme.hair)
                        .frame(maxHeight: .infinity, alignment: drop.zone == .before ? .top : .bottom)
                }
            }
        }
        .onGeometryChange(for: CGRect.self) { proxy in
            tracking ? proxy.frame(in: .global) : .null
        } action: { frame in
            if tracking && !frame.isEmpty { model.rowFrames[item.id] = frame }
        }
        .onDisappear { model.rowFrames[item.id] = nil }
        .id(item.id)
    }

    var body: some View {
        let session = model.session
        let blocks = model.blocks
        let boundary = blocks.prefix { session.tabs[$0.index].pinned }.count
        let scrollTarget = session.selection.map { id in
            model.groups[id] == nil
                ? id
                : blocks.first { item in
                    item.id == id || item.other.map { session.tabs[$0].id == id } == true
                }?.id ?? id
        }
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(blocks.prefix(boundary)) { item in block(item, in: session) }
                    Rectangle().fill(theme.divider)
                        .frame(height: Theme.rule)
                        .padding(.vertical, Theme.inset)
                        .accessibilityHidden(true)
                    ForEach(blocks.dropFirst(boundary)) { item in block(item, in: session) }
                }
                .animation(still ? nil : .easeOut(duration: Theme.fade), value: session.tabs.count)
                .animation(still ? nil : .smooth(duration: Theme.fade), value: model.groups)
                .background {
                    if covered { CoveredTabList().allowsHitTesting(false).accessibilityHidden(true) }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Tabs")
            }
            .onChange(of: scrollTarget, initial: true) {
                if let scrollTarget { proxy.scrollTo(scrollTarget) }
            }
            .onChange(of: model.selected?.pinned) {
                if let scrollTarget { proxy.scrollTo(scrollTarget) }
            }
        }
    }
}

#if DEBUG
    #Preview { TabList(model: TabsModel.preview()) }
    #Preview("Long address") { TabList(model: TabsModel.preview(long: true)) }
#endif
