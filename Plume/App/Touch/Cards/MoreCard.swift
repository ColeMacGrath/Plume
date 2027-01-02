import SwiftUI

/// Everything that is used less often than the strip’s own actions.
struct MoreCard: View {
    /// The window.
    let stage: Stage
    @ScaledMetric(relativeTo: .caption) private var column = 92
    @Environment(\.dynamicTypeSize) private var size

    private enum Entry: Hashable, CaseIterable {
        case endCall, showCalls, pin, split, find, size, downloads, history, bookmarks, bookmark, print, site, layout,
            spaces, settings, forget
    }

    private var entries: [Entry] {
        let browser = stage.browser, tab = browser.tab
        return Entry.allCases.filter { entry in
            switch entry {
            // Only for calls whose controls were put away. Otherwise they are right there on screen.
            case .endCall: hiddenCalls.count == 1
            case .showCalls: !hiddenCalls.isEmpty
            case .pin: !browser.space.isPrivate && tab.canPin
            case .split: browser.pair != nil || stage.canSplitPage
            case .find, .size: tab.page?.failure == nil && tab.browser?.phase == .ready
            // A printed page leaves the private session, so private windows on the Mac don’t offer it either.
            case .print: !browser.space.isPrivate && tab.page?.failure == nil && tab.browser?.phase == .ready
            case .site: !tab.isBlank
            case .bookmark: !browser.space.isPrivate && tab.page?.secureSite != nil
            case .history, .bookmarks: !browser.space.isPrivate
            case .layout: stage.canUseMac || stage.window.rail != nil
            case .downloads, .spaces, .settings: true
            case .forget: browser.space.isPrivate
            }
        }
    }

    private var hiddenCalls: [PageNavigation] { stage.browser.tabs.calls.filter(\.hidesCall) }

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: column), spacing: 4)], spacing: 8) {
            ForEach(entries, id: \.self) { entry in
                Button {
                    choose(entry)
                } label: {
                    VStack(spacing: 8) {
                        Image(systemName: symbol(entry)).font(.title2).frame(height: 28)
                        Text(title(entry)).font(.caption).lineLimit(size.isAccessibilitySize ? nil : 2)
                            .multilineTextAlignment(.center).minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity, minHeight: 78)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
    }

    private func title(_ entry: Entry) -> LocalizedStringKey {
        switch entry {
        case .endCall: "End call"
        case .showCalls: "Show call controls"
        case .pin: stage.browser.tab.isPinnedHere ? "Unpin" : "Pin"
        case .split: stage.browser.pair != nil ? "Leave split" : "Split view"
        case .find: "Find"
        case .size: "Text size"
        case .downloads: "Downloads"
        case .history: "History"
        case .bookmarks: "Bookmarks"
        case .bookmark: "Add bookmark"
        case .print: "Print"
        case .site: "Site"
        case .layout: "Layout"
        case .spaces: "Spaces"
        case .settings: "Settings"
        case .forget: "Close private tabs"
        }
    }

    private func symbol(_ entry: Entry) -> String {
        switch entry {
        case .endCall: "phone.down.fill"
        case .showCalls: "eye"
        case .pin: stage.browser.tab.isPinnedHere ? "pin.slash" : "pin"
        case .split: stage.panes().isStacked ? "rectangle.split.1x2" : "rectangle.split.2x1"
        case .find: "text.magnifyingglass"
        case .size: "textformat.size"
        case .downloads: "arrow.down.circle"
        case .history: "clock"
        case .bookmarks: "book"
        case .bookmark: "bookmark"
        case .print: "printer"
        case .site: "slider.horizontal.3"
        case .layout: "rectangle.3.group"
        case .spaces: "square.stack.3d.up"
        case .settings: "gearshape"
        case .forget: "xmark.circle"
        }
    }

    private func choose(_ entry: Entry) {
        let tab = stage.browser.tab
        switch entry {
        case .endCall:
            let calls = hiddenCalls
            stage.closeCard()
            for call in calls { call.endCall() }
        case .showCalls:
            stage.animate(Feel.drop) {
                for call in hiddenCalls { call.hidesCall = false }
                stage.card = nil
            }
        case .pin:
            stage.closeCard()
            stage.togglePin(tab)
        case .split:
            stage.closeCard()
            if stage.browser.pair != nil { stage.leaveSplit() } else { stage.splitPage() }
        case .find:
            // Let the card return focus and the page settle before the system positions its navigator.
            stage.closeCard { [weak stage, weak tab, weak document = tab.document] in
                guard let stage, let tab, let document, stage.browser.tab === tab,
                    stage.readablePage != nil, tab.document === document
                else { return }
                document.find()
            }
        case .size: stage.open(.size)
        case .bookmark:
            stage.closeCard()
            stage.addBookmark(tab)
        case .print:
            stage.closeCard()
            tab.browser?.requestPrint()
        case .site: stage.open(.site)
        case .layout: stage.open(.layout)
        case .downloads: present(.downloads)
        case .history: present(.history)
        case .bookmarks: present(.bookmarks)
        case .spaces: present(.spaces)
        case .settings: present(.settings)
        case .forget:
            stage.closeCard()
            stage.endPrivate()
        }
    }

    private func present(_ sheet: StageSheet) {
        stage.closeCard()
        stage.sheet = sheet
    }
}

#if DEBUG
    #Preview {
        TouchPreview { MoreCard(stage: $0) }
    }
#endif
