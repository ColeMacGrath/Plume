import SwiftUI

#if DEBUG
    /// The nonrestoring window for checked links from other applications.
    struct MiniWindow: View {
        /// The main registry's memory-only queue.
        let queue: MiniLinks
        /// The current ordinary spaces, never private windows.
        let directory: SpaceDirectory
        @Environment(\.dismissWindow) private var dismiss
        @State private var request: UUID?
        @State private var destination: WebAddress?

        var body: some View {
            VStack(spacing: 0) {
                if let item = queue.current {
                    PeekView(model: item, dismiss: queue.advance) { address in
                        Menu("Open in space") {
                            ForEach(directory.listings) { space in
                                Button {
                                    destination = address
                                    request = space.id
                                } label: {
                                    Text(verbatim: space.name)
                                }
                            }
                        }
                        .disabled(!directory.loaded || directory.busy)
                    }
                    .id(item.id)
                    .disabled(queue.busy)
                }
                if queue.failed {
                    Text("Couldn’t open the tab in this space.").padding(Theme.inset)
                }
            }
            .frame(minWidth: Theme.commandHeight, minHeight: Theme.line)
            .task(id: request) {
                guard let request, let destination else { return }
                await queue.keep(destination, in: request)
                self.destination = nil
                self.request = nil
            }
            .onChange(of: queue.current?.id, initial: true) {
                if queue.current == nil { dismiss(id: "mini") }
            }
            .onDisappear { queue.clear() }
        }
    }
#endif
