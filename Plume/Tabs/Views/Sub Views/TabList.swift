import SwiftUI

/// The independently scrolling destinations in one space.
struct TabList<Host: TabHost>: View {
    /// The window with the available destinations and their ordering.
    let host: Host
    /// Gives the keyboard back to the page after a finished click or drag.
    var leave: () -> Void = {}
    /// Whether the list stands in the rail, where every destination is an icon.
    var rail = false
    @Environment(\.plumeTheme) private var theme
    #if os(macOS)
        @Environment(\.tabListCovered) private var covered
    #endif
    @Environment(\.accessibilityReduceMotion) private var still

    private var model: TabsModel { host.tabs }

    /// Whether a pin fits among the others.
    ///
    /// A group or a call needs the whole width for its controls.
    private func isTile(_ tab: Tab) -> Bool {
        !rail && tab.pinned && model.groups[tab.id] == nil && model.call(in: tab.id) == nil
    }

    private func row(_ index: Int, in session: TabSession) -> some View {
        let tab = session.tabs[index]
        return TabRow(
            host: host, original: tab, badge: model.decoration(for: tab.id), offset: index, leave: leave,
            style: rail ? .rail : isTile(tab) ? .tile : .row)
    }

    @ViewBuilder private func entry(_ index: Int?, in session: TabSession) -> some View {
        if let index {
            row(index, in: session)
        } else if rail {
            Image(systemName: "plus")
                .foregroundStyle(theme.muted)
                .frame(width: Theme.railTile.width, height: Theme.railTile.height)
                .background(theme.field, in: RoundedRectangle(cornerRadius: Theme.gap))
                .accessibilityLabel("Drag a tab here")
                .accessibilityIdentifier("vacantSide")
        } else {
            Label("Drag a tab here", systemImage: "plus")
                .font(.callout)
                .foregroundStyle(theme.muted)
                .frame(maxWidth: .infinity, minHeight: Theme.tab)
                .background(theme.field, in: RoundedRectangle(cornerRadius: Theme.gap))
                .accessibilityIdentifier("vacantSide")
        }
    }

    private func groupHeader(_ group: TabGroup) -> some View {
        HStack(spacing: Theme.compact) {
            Image(systemName: host.stacksPanes ? "rectangle.split.1x2" : "rectangle.split.2x1")
                .foregroundStyle(theme.accent)
                .accessibilityHidden(true)
            Text("Split view").font(.callout.weight(.semibold)).lineLimit(1)
            Spacer(minLength: 0)
            Button {
                host.exchangeSides(group.anchor)
            } label: {
                Label("Swap sides", systemImage: "arrow.left.arrow.right")
                    .frame(width: Theme.control, height: Theme.control).contentShape(Rectangle())
            }
            .help("Swap sides").accessibilityIdentifier("swapSides")
            Button {
                host.part(group.anchor)
            } label: {
                Label("Ungroup", systemImage: "rectangle.on.rectangle.slash")
                    .frame(width: Theme.control, height: Theme.control).contentShape(Rectangle())
            }
            .help("Ungroup").accessibilityIdentifier("ungroupTabs")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.plain)
        .padding(.leading, Theme.gap)
        .foregroundStyle(theme.ink)
    }

    private func block(_ item: SidebarBlock, in session: TabSession) -> some View {
        let beside = isTile(session.tabs[item.index])
        let shape = RoundedRectangle(cornerRadius: beside ? Theme.tileRadius : Theme.space)
        let drop = model.rowDrop
        let tracking = model.draggingRow
        return VStack(spacing: 0) {
            if let group = item.group {
                let left = model.leftSide(of: item.id) == true
                let active = model.session.selection.flatMap { model.groups[$0] } == group
                VStack(spacing: Theme.compact) {
                    if !rail { groupHeader(group) }
                    entry(left ? item.index : item.other, in: session)
                    entry(left ? item.other : item.index, in: session)
                }
                .padding(rail ? Theme.hair : Theme.compact)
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
                    let before = drop.zone == .before
                    Capsule().fill(theme.accent)
                        .frame(width: beside ? Theme.hair : nil, height: beside ? nil : Theme.hair)
                        .frame(
                            maxWidth: .infinity, maxHeight: .infinity,
                            alignment: beside ? (before ? .leading : .trailing) : (before ? .top : .bottom)
                        )
                        // The line stands in the space between two tiles.
                        .padding(.horizontal, beside ? -Theme.tileGap / 2 - Theme.rule : 0)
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
                // The pins stay outside the lazy list, so a new one can be scrolled to from far down.
                VStack(spacing: Theme.hair) {
                    PinLayout {
                        ForEach(blocks.prefix(boundary)) { item in
                            block(item, in: session)
                                .layoutValue(
                                    key: PinLayout.Wide.self, value: !rail && !isTile(session.tabs[item.index]))
                        }
                    }
                    #if os(iOS)
                        .modifier(ScrollingPins())
                    #endif
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Pinned sites")
                    .accessibilityHidden(boundary == 0)
                    Rectangle().fill(theme.divider)
                        .frame(width: rail ? Theme.row : nil, height: Theme.rule)
                        .padding(.vertical, Theme.gap)
                        .padding(.horizontal, rail ? 0 : Theme.gap)
                        .accessibilityHidden(true)
                    LazyVStack(spacing: Theme.hair) {
                        ForEach(blocks.dropFirst(boundary)) { item in block(item, in: session) }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Tabs")
                }
                .frame(maxWidth: rail ? Theme.railTile.width : .infinity)
                .frame(maxWidth: .infinity)
                // Room for the ring and the badges, which the scroll area would cut off.
                .padding(.top, rail ? Theme.hair : Theme.status)
                .padding(.horizontal, rail ? 0 : Theme.status)
                .animation(still ? nil : .easeOut(duration: Theme.fade), value: session.tabs.count)
                .animation(still ? nil : .smooth(duration: Theme.fade), value: model.groups)
                #if os(macOS)
                    .background {
                        if covered { CoveredTabList().allowsHitTesting(false).accessibilityHidden(true) }
                    }
                #endif
            }
            .scrollIndicators(rail ? .never : .automatic)
            // The scroll area grows by the same amount, so the tabs stay where they are.
            .padding(.top, rail ? 0 : Theme.hair - Theme.status)
            .padding(.horizontal, rail ? 0 : -Theme.status)
            .onChange(of: rail, initial: true) { model.tiled = !rail }
            .onChange(of: scrollTarget, initial: true) {
                if let scrollTarget { proxy.scrollTo(scrollTarget) }
            }
            .onChange(of: model.selected?.pinned) {
                // The row moves from one list to the other, so its new place exists only after this update.
                Task { if let scrollTarget { proxy.scrollTo(scrollTarget) } }
            }
        }
    }
}

#if DEBUG && os(macOS)
    #Preview { TabList(host: TabsModel.preview()) }
    #Preview("Rail") { TabList(host: TabsModel.preview(), rail: true).frame(width: Theme.rail) }
    #Preview("Long address") { TabList(host: TabsModel.preview(long: true)) }
#endif
