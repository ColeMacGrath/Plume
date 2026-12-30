#if os(macOS)
    import AppKit
    import SwiftUI
    import Testing
    @testable import Plume

    /// Checks which window asks about sync when the coordinator arrives late.
    @MainActor struct SyncNoticeTests {
        private struct Window: View {
            let model: SyncModel
            var body: some View { Color.clear.modifier(SyncNotice(model: model, isActive: true)) }
        }

        /// The window comes to the front while storage still opens, so the first coordinator has nothing to ask.
        @Test func `A window already in front asks once the real coordinator is ready`() async throws {
            let name = "sync-fixture-" + UUID().uuidString
            let defaults = try #require(UserDefaults(suiteName: name))
            defer { defaults.removePersistentDomain(forName: name) }
            let early = SyncModel(), late = SyncModel(defaults: defaults, scope: name) {}
            defer { try? DecisionReceipt.remove("switch." + SyncEnvironment.production.consentKey + name) }
            try #require(!early.needsNotice && late.needsNotice)
            let host = NSHostingView(rootView: Window(model: early))
            host.frame = NSRect(x: 0, y: 0, width: 200, height: 100)
            host.layoutSubtreeIfNeeded()
            #expect(late.noticeWindow == nil)
            host.rootView = Window(model: late)
            host.layoutSubtreeIfNeeded()
            for _ in 0..<200 where late.noticeWindow == nil { try await Task.sleep(for: .milliseconds(10)) }
            #expect(late.noticeWindow != nil && late.needsNotice)
        }
    }
#endif
