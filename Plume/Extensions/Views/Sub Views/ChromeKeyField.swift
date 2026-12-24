import AppKit
import SwiftUI

/// Records new keys for one command after a click.
struct ChromeKeyField: View {
    /// The command, for assistive apps.
    let name: Text
    /// The keys it has now.
    let keys: ChromeShortcut?
    /// Receives the new keys, or nil to remove them.
    let change: (ChromeShortcut?) -> Void
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: Theme.compact) {
            Button {
                if recording { stop() } else { record() }
            } label: {
                if recording {
                    Text("Type the keys")
                } else if let keys {
                    Text(verbatim: keys.title)
                } else {
                    Text("None")
                }
            }
            .accessibilityLabel(name)
            .accessibilityValue(keys.map { Text(verbatim: $0.title) } ?? Text("None"))
            .accessibilityHint("Records new keys. Escape cancels.")
            if keys != nil, !recording {
                Button("Remove keys", systemImage: "xmark.circle.fill") { change(nil) }
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
                    .help("Remove keys")
            }
        }
        .onDisappear { stop() }
    }

    private func record() {
        recording = true
        // Menus would otherwise take the keys before a control sees them.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { event in
            if event.type == .leftMouseDown {
                stop()
                return event
            }
            let plain = event.modifierFlags.isDisjoint(with: [.command, .control, .option])
            // Tab still moves on, so nobody is trapped here.
            if plain, event.keyCode == 48 {
                stop()
                return event
            }
            if plain, event.keyCode == 53 {
                stop()
            } else if let keys = ChromeShortcut(event) {
                stop()
                change(keys)
            }
            return nil
        }
    }

    private func stop() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
