import SwiftUI
import Testing
@testable import Plume

#if os(macOS)
    import AppKit
#endif

/// Covers the binding space including defaults, alternatives and protected browser keys.
@MainActor struct SettingsTests {
    #if !PLUME_STORE
        @Test func assistantAccess() async throws {
            // A freshly built test host can enter the suite before Launch Services lists it.
            // Establish the same live-process prerequisite used by the Settings window.
            let bundle = try #require(Bundle.main.bundleIdentifier)
            let pid = ProcessInfo.processInfo.processIdentifier
            func listed() -> Bool {
                NSRunningApplication.runningApplications(withBundleIdentifier: bundle)
                    .contains { !$0.isTerminated && $0.processIdentifier == pid }
            }
            let deadline = ContinuousClock.now + .seconds(2)
            while !listed(), .now < deadline { try await Task.sleep(for: .milliseconds(50)) }
            try #require(listed())
            let suite = "PlumeAssistant-" + UUID().uuidString
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            #expect(AssistantAccess.grant(in: defaults) == nil)
            for invalid in [true, "enabled", ["wrong"]] as [Any] {
                defaults.set(invalid, forKey: AssistantAccess.key)
                #expect(AssistantAccess.grant(in: defaults) == nil)
            }
            let generation = UUID()
            defaults.set(generation.uuidString, forKey: AssistantAccess.key)
            AssistantAccess.report("Codex", generation: generation, in: defaults)
            #expect(AssistantAccess.connections(in: defaults).map(\.id) == [pid])
            #expect(AssistantAccess.connections(in: defaults).map(\.family) == ["Codex"])
            AssistantAccess.disconnect(in: defaults)
            #expect(AssistantAccess.connections(in: defaults).isEmpty)
            AssistantAccess.report("private input", generation: generation, in: defaults)
            #expect(AssistantAccess.connections(in: defaults).map(\.family) == [""])
            #expect(!String(describing: defaults.persistentDomain(forName: suite)).contains("private input"))
            defaults.set(UUID().uuidString, forKey: AssistantAccess.key)
            #expect(AssistantAccess.connections(in: defaults).isEmpty)
            AssistantAccess.report("Claude", generation: generation, in: defaults)
            #expect(AssistantAccess.connections(in: defaults).isEmpty)
        }

        @Test func setupFormats() throws {
            let path = #"/Applications/Bird's "Plume" \$(say no).app/Contents/MacOS/Plume"#
            for option in AssistantSetup.allCases {
                #expect(option.snippet(executable: nil) == nil)
                #expect(option.snippet(executable: "relative") == nil)
                #expect(option.snippet(executable: "/tmp/\nspoof") == nil)
                #expect(option.snippet(executable: "/tmp/\u{202e}spoof") == nil)
                let snippet = try #require(option.snippet(executable: path))
                switch option {
                case .codex:
                    #expect(snippet.hasPrefix("[mcp_servers.plume]\ncommand = "))
                    #expect(snippet.hasSuffix(#"args = ["--mcp"]"#))
                    let command = String(snippet.split(separator: "\n")[1].dropFirst("command = ".count))
                    #expect(try JSONDecoder().decode(String.self, from: Data(command.utf8)) == path)
                case .codexCLI, .claudeCode:
                    let command =
                        option == .codexCLI ? "codex mcp add" : "claude mcp add --transport stdio --scope user"
                    #expect(
                        snippet == command
                            + #" plume -- '/Applications/Bird'\''s "Plume" \$(say no).app/Contents/MacOS/Plume' --mcp"#)
                case .claudeChat, .generic:
                    let object = try #require(
                        try JSONSerialization.jsonObject(with: Data(snippet.utf8)) as? [String: Any])
                    let servers = object["mcpServers"] as? [String: [String: Any]]
                    let entry = option == .generic ? object : try #require(servers?["plume"])
                    #expect(entry["command"] as? String == path)
                    #expect(entry["args"] as? [String] == ["--mcp"])
                }
            }
        }
    #endif

    @Test(
        arguments: [
            ("en", ""), ("en-GB", ""), ("es", "es/"), ("es-419", "es/"), ("es-MX", "es/"), ("est", ""), ("fr", ""),
            ("Base", ""), ("", ""), (nil, ""),
        ] as [(String?, String)])
    func `Plume’s website opens in the app’s language`(language: String?, folder: String) throws {
        let addresses = try WebsitePage.allCases.map { try #require($0.address(in: language)).url.absoluteString }
        #expect(
            addresses == ["privacy", "support"].map { "https://colemacgrath.github.io/Plume/\(folder)\($0)/" })
    }

    @Test func `The links to Plume’s website have Spanish words and carry nothing about the person`() throws {
        let path = try #require(Bundle.main.path(forResource: "es", ofType: "lproj"))
        let spanish = try #require(Bundle(path: path))
        let titles = ["Privacy Policy", "Support"].map { spanish.localizedString(forKey: $0, value: nil, table: nil) }
        #expect(titles == ["Política de privacidad", "Ayuda"])
        for page in WebsitePage.allCases {
            let address = try #require(page.address())
            #expect(address.authority == "colemacgrath.github.io" && address.url.scheme == "https")
            #expect(address.url.query() == nil && address.url.fragment() == nil)
        }
    }

    #if os(macOS)
        /// The link then goes to the system instead of doing nothing.
        @Test func `Settings can’t open a page without an ordinary window`() throws {
            let address = try #require(WebsitePage.privacy.address())
            #expect(!WindowSessions().directory.openPage(address))
        }
    #endif

    @Test func `Only a known pane can be restored and resetting shortcuts preserves it`() throws {
        let suite = "PlumeSettings-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("unknown", forKey: "settingsPane")
        let settings = SettingsModel(defaults: defaults)
        #expect(settings.pane == .general)
        for pane in SettingsModel.Pane.allCases.reversed() {
            settings.pane = pane
            settings.reset()
            #expect(SettingsModel(defaults: defaults).pane == pane)
        }
        settings.pane = .privacy
        #expect(SettingsModel().pane == .general)
    }

    #if os(macOS)
        @Test func `The sidebar shortcut persists and resets without taking PDF export`() throws {
            let suite = "PlumeSidebarKeys-" + UUID().uuidString
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let settings = SettingsModel(defaults: defaults)
            #expect(settings.keys(.sidebar).key == "s")
            #expect(settings.keys(.sidebar).modifiers == .command)
            settings[.sidebar] = true
            let reopened = SettingsModel(defaults: defaults)
            #expect(reopened.keys(.sidebar).key == "s")
            #expect(reopened.keys(.sidebar).modifiers == [.control, .command])
            reopened.reset()
            #expect(SettingsModel(defaults: defaults).keys(.sidebar).modifiers == .command)
            #expect(BrowserKeys.reserved("s", [.control, .command]))
            #expect(BrowserKeys.reserved("h", [.control, .command]))
            #expect(BrowserKeys.reserved("S", [.shift, .command]))
            #expect(!BrowserKeys.reserved("s", [.option, .command]))
        }
    #endif

    @Test func `Shelf choices persist and reject unknown values`() throws {
        let suite = "PlumeShelf-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsModel(defaults: defaults)
        #expect(settings.shelfTuning == .compact)
        settings.shelfSize = .large
        settings.shelfMagnification = .off
        settings.reset()
        let reopened = SettingsModel(defaults: defaults)
        #expect(reopened.shelfSize == .large)
        #expect(reopened.shelfMagnification == .off)
        #expect(reopened.shelfTuning.rest == reopened.shelfTuning.largest)
        defaults.set(999, forKey: "shelfSize")
        defaults.set(-100, forKey: "shelfMagnification")
        #expect(SettingsModel(defaults: defaults).shelfTuning == .compact)
    }

    @Test func `Ordinary extra tracking is opt-in and persists independently`() throws {
        let suite = "PlumeTracking-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsModel(defaults: defaults)
        #expect(!settings.ordinaryExtraTracking)
        let policy = ProtectionPolicy()
        policy.useOrdinaryDefault(settings.trackingDefault)
        settings.ordinaryExtraTracking = true
        #expect(policy.rules("birds.example") == DocumentProtection())
        settings.reset()
        #expect(SettingsModel(defaults: defaults).ordinaryExtraTracking)
        settings.ordinaryExtraTracking = false
        #expect(!SettingsModel(defaults: defaults).ordinaryExtraTracking)
        #expect(!policy.rules("birds.example").extraTracking)
    }

    @Test func `No keyboard preset collides with another command`() {
        let fixed: [KeyboardShortcut] = [
            .init("w", modifiers: [.command, .shift]),
            .init("q"), .init("w"), .init("n"), .init("t"), .init("l"), .init(","), .init("d"),
            .init("p"), .init("f"), .init("g"), .init("="), .init("-"), .init("0"), .init("r"), .init("."),
            .init("h", modifiers: [.control, .command]), .init("s", modifiers: [.shift, .command]),
            .init("n", modifiers: [.shift, .command]), .init("g", modifiers: [.shift, .command]),
            .init("t", modifiers: [.shift, .command]), .init("j", modifiers: [.option, .command]),
            .init(.leftArrow, modifiers: [.option, .command]), .init(.rightArrow, modifiers: [.option, .command]),
        ]
        let numbers = (1...9).map { KeyboardShortcut(KeyEquivalent(Character(String($0)))) }
        let keys = fixed + numbers + Shortcut.allCases.flatMap { [$0.binding(false).keys, $0.binding(true).keys] }
        for (index, item) in keys.enumerated() {
            #expect(!keys.dropFirst(index + 1).contains { $0.key == item.key && $0.modifiers == item.modifiers })
        }
        let preferences = SettingsModel()
        for command in Shortcut.allCases { preferences[command] = true }
        #expect(preferences.customized)
        preferences.reset()
        #expect(Shortcut.allCases.allSatisfy { !preferences[$0] })
    }

    #if os(macOS)
        @Test(arguments: ["T", "s", "q", "w", "n", "l", ",", "r", ".", "h", "m"] + (1...9).map(String.init))
        func `Protected keys belong to the Mac even with website focus`(key: String) {
            #expect(BrowserKeys.reserved(key, [.command, .capsLock]))
            #expect(!BrowserKeys.reserved(key, []))
            #expect(!BrowserKeys.reserved("x", .command))
            #expect(BrowserKeys.reserved("W", [.command, .shift]))
            #expect(BrowserKeys.reserved("k", [.command, .option]))
            #expect(BrowserKeys.reserved("k", [.command, .control]))
        }
    #endif

    #if os(macOS)
        /// Google Meet mutes with Command-D, and editors have their own Find, zoom and print.
        @Test func `Pages may use the keys that aren’t about the browser`() {
            for key in ["d", "f", "p", "=", "-", "0", "g", "c", "v"] { #expect(!BrowserKeys.reserved(key, .command)) }
            #expect(BrowserKeys.reserved("j", [.option, .command]))
            #expect(BrowserKeys.reserved("\u{F702}", [.option, .command, .function, .numericPad]))
            #expect(BrowserKeys.reserved("\u{F703}", [.option, .command, .function, .numericPad]))
            #expect(!BrowserKeys.reserved("\u{F702}", .command))
        }
    #endif

    #if os(macOS)
        /// A Russian keyboard types ⌘Д where the menu shows ⌘L. The page must not get it.
        @Test func `Protected keys work on every keyboard layout`() throws {
            func press(_ typed: String, code: UInt16, _ flags: NSEvent.ModifierFlags = .command) throws -> NSEvent {
                try #require(
                    NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                        context: nil,
                        characters: typed, charactersIgnoringModifiers: typed, isARepeat: false, keyCode: code))
            }
            #expect(BrowserKeys.reserved(try press("l", code: 37), loading: false))
            #expect(!BrowserKeys.reserved(try press("d", code: 2), loading: false))
            #expect(!BrowserKeys.reserved(try press("l", code: 37, []), loading: false))
            // Stop is only Plume’s while something loads.
            #expect(BrowserKeys.reserved(try press(".", code: 47), loading: true))
            #expect(!BrowserKeys.reserved(try press(".", code: 47), loading: false))
            // The event keeps the Cyrillic letter, and the layout gives the Latin one for Command.
            let russian = try press("д", code: 37)
            try #require(russian.characters(byApplyingModifiers: .command)?.lowercased() == "l")
            #expect(BrowserKeys.reserved(russian, loading: false))
        }
    #endif
}
