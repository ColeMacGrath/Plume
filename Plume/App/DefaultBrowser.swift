import SwiftUI

/// Offers only a deliberate, system-confirmed change to web link handling.
struct DefaultBrowser: View {
    @State private var requesting = false
    @State private var failed = false
    @State private var selected = false
    @Environment(\.appearsActive) private var active

    var body: some View {
        Section {
            HStack {
                Label("Default browser", systemImage: "globe")
                Spacer()
                #if DEBUG
                    Text("Available in Release").foregroundStyle(.secondary)
                #else
                    if selected {
                        Label("Plume", systemImage: "checkmark.circle")
                    } else {
                        Button("Make Default…") { requesting = true }
                            .disabled(requesting)
                    }
                #endif
            }
            if failed {
                Text("Check the default web browser in System Settings. Some links may still use another app.")
            }
        }
        #if !DEBUG
            .onChange(of: active, initial: true) {
                if active && !requesting {
                    selected = Self.schemes.allSatisfy(Self.handles)
                    if selected { failed = false }
                }
            }
            .task(id: requesting) {
                guard requesting else { return }
                defer {
                    selected = Self.schemes.allSatisfy(Self.handles)
                    failed = !selected
                    requesting = false
                }
                for scheme in Self.schemes where !Self.handles(scheme) {
                    guard !Task.isCancelled else { return }
                    do {
                        try await NSWorkspace.shared.setDefaultApplication(
                            at: Bundle.main.bundleURL, toOpenURLsWithScheme: scheme)
                        // Launch Services can publish a confirmed change after the reply.
                        for _ in 0..<10 where !Self.handles(scheme) {
                            try await Task.sleep(for: .milliseconds(100))
                        }
                        guard Self.handles(scheme) else { return }
                    } catch { return }
                }
            }
        #endif
    }

    #if !DEBUG
        private static let schemes = ["http", "https"]

        private static func handles(_ scheme: String) -> Bool {
            guard let url = URL(string: scheme + "://browser.example/"),
                let application = NSWorkspace.shared.urlForApplication(toOpen: url)
            else { return false }
            return application.resolvingSymlinksInPath() == Bundle.main.bundleURL.resolvingSymlinksInPath()
        }
    #endif
}
