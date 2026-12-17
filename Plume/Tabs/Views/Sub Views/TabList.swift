import SwiftUI

/// A window's available destinations, including pins without a live page.
struct TabList: View {
    /// The tabs available to select.
    let model: TabsModel
    /// Whether the list is visible.
    @Binding var listing: Bool

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Theme.gap) {
                ForEach(model.session.tabs.enumerated(), id: \.element.id) { index, tab in
                    Button {
                        model.select(tab.id)
                        listing = false
                    } label: {
                        HStack {
                            if tab.parent != nil {
                                Image(systemName: "arrow.turn.down.right").accessibilityLabel("Related tab")
                            }
                            Text(index + 1, format: .number)
                            if let address = tab.address {
                                Text(verbatim: address.authority).lineLimit(1).truncationMode(.head)
                            } else {
                                Text("Offline article")
                            }
                            Spacer()
                            if tab.pinned { Image(systemName: "pin") }
                            if tab.id == model.session.selection {
                                Image(systemName: "checkmark")
                            } else if tab.state == .closed {
                                Text("Closed")
                            } else if tab.state == .asleep {
                                Text("Asleep")
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("tab-\(index + 1)")
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Tabs")
            .padding(Theme.gap)
        }
        .frame(maxHeight: Theme.picker)
    }
}

#if DEBUG
    #Preview { TabList(model: TabsModel.preview(), listing: .constant(true)) }
    #Preview("Long address") { TabList(model: TabsModel.preview(long: true), listing: .constant(true)) }
#endif
