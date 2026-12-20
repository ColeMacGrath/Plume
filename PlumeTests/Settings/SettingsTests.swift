import AppKit
import SwiftUI
import Testing
@testable import Plume

/// Covers the binding space including defaults, alternatives and protected browser keys.
@MainActor struct SettingsTests {
    @Test func `Only a known pane can be restored and resetting shortcuts preserves it`() throws {
        let suite = "PlumeSettings-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("unknown", forKey: "settingsPane")
        let settings = SettingsModel(defaults: defaults)
        #expect(settings.pane == .general)
        #expect(!settings.keepFlaggedDownloads)
        settings.keepFlaggedDownloads = true
        #expect(SettingsModel(defaults: defaults).keepFlaggedDownloads)
        #expect(!SettingsModel().keepFlaggedDownloads)
        for pane in SettingsModel.Pane.allCases.reversed() {
            settings.pane = pane
            settings.reset()
            #expect(SettingsModel(defaults: defaults).pane == pane)
        }
        settings.pane = .privacy
        #expect(SettingsModel().pane == .general)
    }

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

    @Test(arguments: ["T", "s", "q", "w", "n", "l", ",", "1", "2", "3", "4", "5", "6", "7", "8", "9"])
    func `Protected keys belong to the Mac even with website focus`(key: String) {
        #expect(BrowserKeys.reserved(key, [.command, .capsLock]))
        #expect(!BrowserKeys.reserved(key, []))
        #expect(!BrowserKeys.reserved("x", .command))
        #expect(BrowserKeys.reserved("W", [.command, .shift]))
        #expect(BrowserKeys.reserved("k", [.command, .option]))
        #expect(BrowserKeys.reserved("k", [.command, .control]))
    }
}
