import Foundation
import Testing
import WebKit
@testable import Plume

/// Checks the effective WebKit policy without making a network request.
@MainActor struct HardeningTests {
    @Test func `A space, private browsing and all websites have independent defaults`() throws {
        guard #available(macOS 26.4, *) else { return }
        let settings = SettingsModel()
        let first = settings.hardening(for: UUID()), second = settings.hardening(for: UUID())
        let a = ProtectionPolicy(), b = ProtectionPolicy(), secret = ProtectionPolicy()
        a.useHardening(first)
        b.useHardening(second)
        secret.useHardening(settings.privateHardening)
        let site = "birds.example"
        let temporary = settings.hardening(for: nil)
        #expect(temporary.enabled)
        temporary.scope.enabled = false
        #expect(!temporary.enabled && settings.hardening(for: nil).enabled)
        let old = a.revision
        #expect(!a.rules(site).hardened && !b.rules(site).hardened)
        #expect(secret.rules(site).hardened)
        first.scope.enabled = true
        #expect(a.rules(site).hardened && !b.rules(site).hardened)
        #expect(!a.canResume(site, observedRevision: old))
        #expect(a.canResume(site, observedRevision: a.revision))
        #expect(b.canResume(site))
        settings.privateHardening.scope.enabled = false
        #expect(!secret.rules(site).hardened && a.rules(site).hardened)
        let revision = secret.revision
        first.all.enabled = true
        #expect(temporary.enabled)
        #expect(a.rules(site).hardened && b.rules(site).hardened && secret.rules(site).hardened)
        #expect(!secret.canResume(site, observedRevision: revision))
        let prefs = WKWebpagePreferences()
        #expect(secret.rules(site).apply(to: prefs).isApplied)
        #expect(prefs.securityRestrictionMode != .none)
        first.all.enabled = false
        #expect(a.rules(site).hardened && !b.rules(site).hardened && !secret.rules(site).hardened)
    }

    @Test func `Other site edits follow new defaults and explicit exceptions stay in one store`() throws {
        guard #available(macOS 26.4, *) else { return }
        let defaults = SettingsModel().privateHardening
        let a = ProtectionPolicy(), b = ProtectionPolicy()
        a.useHardening(defaults)
        b.useHardening(defaults)
        let site = "birds.example"
        a.set(site, to: DocumentProtection(fingerprinting: false, hardened: true))
        defaults.scope.enabled = false
        #expect(!a.rules(site).hardened)
        defaults.scope.enabled = true
        a.set(site, to: DocumentProtection(fingerprinting: false))
        #expect(!a.rules(site).hardened && b.rules(site).hardened)
        #expect(a.rules("birds.example:8443").hardened)
        #expect(!a.rules(site).meets(a.rules("nests.example")))
        a.reset(site)
        #expect(a.rules(site).hardened)
        a.set(site, to: DocumentProtection())
        a.clear()
        #expect(a.rules(site).hardened)
    }

    @Test func `A sealed choice survives relaunch and a deleted or stale choice cannot turn hardening off`() throws {
        guard #available(macOS 26.4, *) else { return }
        let id = UUID(), name = id.uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let key = "protected.hardening." + name
        let choice = SettingsModel(defaults: defaults).hardening(for: id).scope
        #expect(!choice.enabled)
        choice.enabled = true
        choice.enabled = false
        let stale = try #require(defaults.data(forKey: key))
        #expect(!SettingsModel(defaults: defaults).hardening(for: id).scope.enabled)
        choice.enabled = true
        defaults.set(stale, forKey: key)
        #expect(SettingsModel(defaults: defaults).hardening(for: id).scope.enabled)
        defaults.removeObject(forKey: key)
        #expect(SettingsModel(defaults: defaults).hardening(for: id).scope.enabled)
        try DecisionReceipt.forget(space: id)
    }
}
