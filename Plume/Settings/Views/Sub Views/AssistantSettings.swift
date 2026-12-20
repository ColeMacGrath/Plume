import SwiftUI

/// Controls all local assistant sessions without starting a server or opening a port.
struct AssistantSettings: View {
    @AppStorage(AssistantAccess.key) private var grant: String?
    @AppStorage(AssistantAccess.changes) private var changes: String?
    @Environment(\.appearsActive) private var active
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var connections: [AssistantAccess.Connection] = []
    /// Presents instructions from the containing form.
    @Binding var showingSetup: Bool
    @Environment(\.plumeTheme) private var theme

    private var enabled: Bool { grant.flatMap(UUID.init(uuidString:)) != nil }

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { enabled }, set: { grant = $0 ? UUID().uuidString : nil })) {
                Label("Allow MCP assistants", systemImage: "lock.shield")
            }
            .toggleStyle(.switch)
            .accessibilityIdentifier("assistantAccess")
            HStack {
                VStack(alignment: .leading, spacing: Theme.space) {
                    if !enabled {
                        Text("Access is off").accessibilityIdentifier("assistantOff")
                    } else if connections.isEmpty {
                        Text("No assistants connected").accessibilityIdentifier("assistantIdle")
                    } else {
                        Text("Connected · Unverified names").font(.headline)
                        ForEach(connections) { connection in
                            let name =
                                connection.family.isEmpty ? String(localized: "Unknown client") : connection.family
                            Text("\(name) · Plume PID \(String(connection.id))")
                        }
                    }
                }
                .animation(still ? nil : .easeOut(duration: Theme.questionFade), value: connections)
                Spacer()
                Button("Set Up…") { showingSetup = true }
                    .accessibilityIdentifier("assistantSetup")
            }
            .onChange(of: changes, initial: true) { refresh() }
            .onChange(of: grant) { refresh() }
            .onChange(of: active) { if active { refresh() } }
            .onReceive(
                NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)
            ) { _ in
                if !connections.isEmpty { refresh() }
            }
        } footer: {
            Text(
                "Review each request or allow automatic browsing in a temporary window. Turning this off ends all MCP sessions."
            )
            .font(.callout).foregroundStyle(theme.ink)
        }
    }

    private func refresh() {
        connections = enabled ? AssistantAccess.connections() : []
    }
}

#if DEBUG
    #Preview { Form { AssistantSettings(showingSetup: .constant(false)) }.formStyle(.grouped) }
#endif
