import AppKit
import Foundation
import Testing
import WebKit

@testable import Plume

/// Checks the light appearance veto and opt-out scope without navigating.
@MainActor struct SiteColorsTests {
    @Test(arguments: [false, true], [false, true])
    func `Only an eligible page in dark appearance may be adapted`(dark: Bool, master: Bool) {
        for includes in [false, true] {
            let enabled = SiteColors.active(dark: dark, enabled: master, eligible: includes)
            #expect(enabled == (dark && master && includes))
        }
    }

    @Test func `A site exception follows its ordinary space and never a temporary window`() throws {
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let id = UUID()
        let ordinary = SiteColors(id: id, defaults: defaults)
        ordinary.set("birds.example", adapt: false)
        let restored = SiteColors(id: id, defaults: defaults)
        #expect(!restored.adapts("birds.example"))
        #expect(restored.adapts("birds.example:8443"))
        #expect(SiteColors(id: UUID(), defaults: defaults).adapts("birds.example"))
        let temporary = SiteColors(defaults: defaults)
        temporary.setEnabled(true)
        temporary.set("private.example", adapt: false)
        #expect(!SiteColors(defaults: defaults).enabled)
        #expect(SiteColors(defaults: defaults).adapts("private.example"))
        // Off until chosen, and then only in this space.
        #expect(!restored.enabled)
        restored.setEnabled(true)
        #expect(SiteColors(id: id, defaults: defaults).enabled)
        #expect(!SiteColors(id: UUID(), defaults: defaults).enabled)
        let settings = String(describing: defaults.persistentDomain(forName: name))
        #expect(!settings.contains("birds.example"))
        #expect(!settings.contains("private.example"))
        restored.erase()
        #expect(SiteColors(id: id, defaults: defaults).adapts("birds.example"))
    }

    @available(macOS 27.3, *)
    @Test func `A live preference follows both site and appearance without another navigation`() throws {
        let prefs = WKPreferences()
        let colors = SiteColors()
        let page = PageColors(settings: colors, preferences: prefs, address: AddressInput.destination("birds.example"))
        page.changed(try #require(NSAppearance(named: .darkAqua)))
        #expect(PrivateWebKit.live.isAdaptiveDarkModeEnabled(on: prefs) == false)
        colors.setEnabled(true)
        #expect(PrivateWebKit.live.isAdaptiveDarkModeEnabled(on: prefs) == true)
        colors.set("birds.example", adapt: false)
        #expect(PrivateWebKit.live.isAdaptiveDarkModeEnabled(on: prefs) == false)
        page.select(AddressInput.destination("other.example"))
        #expect(PrivateWebKit.live.isAdaptiveDarkModeEnabled(on: prefs) == true)
        page.changed(try #require(NSAppearance(named: .aqua)))
        #expect(PrivateWebKit.live.isAdaptiveDarkModeEnabled(on: prefs) == false)
    }
}
