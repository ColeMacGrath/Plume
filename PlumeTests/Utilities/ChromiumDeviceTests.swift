#if PLUME_TEST_DEVICES
    import AppKit
    import AVFoundation
    import Foundation
    import Testing
    import XPC

    @testable import Plume

    /// Runs calls with Chromium’s simulated camera and microphone.
    ///
    /// Only a host with the bundle suffix `.offlineaudit.debug` compiles this suite, because only that engine starts with
    /// simulated devices. A normal run doesn’t list it, so it can’t count a scenario that never ran. macOS can still ask
    /// for the microphone once. See <doc:Testing>.
    @Suite(.serialized, .disposableProfiles) @MainActor struct ChromiumDeviceTests {
        init() throws {
            try #require(ChromiumEngine.installed)
            try #require(Bundle.main.bundleIdentifier?.hasSuffix(".offlineaudit.debug") == true)
        }

        /// Allows a simulated microphone and waits until the page releases it.
        @Test func offlineMicrophone() async throws {
            let address = try #require(AddressInput.destination("https://plume-call.invalid/audio"))
            let initial = PageRestoration(address: address, engine: .chromium)
            let engine = ChromiumPage(storage: WebKitStorage(), space: nil, restoration: initial)
            let policy = ScriptPolicy.preview(available: true, failure: nil)
            engine.status.scripts = policy
            let rect = NSRect(x: 0, y: 0, width: 640, height: 480)
            let window = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
            let host = NSView(frame: rect)
            window.contentView = host
            let view = engine.open { _ in }
            defer { engine.close(); window.contentView = nil }
            view.frame = rect
            host.addSubview(view)
            view.layoutSubtreeIfNeeded()
            let ready = "Ready"
            for _ in 0..<300 where engine.status.decoration.title != ready && engine.status.failure == nil {
                try await Task.sleep(for: .milliseconds(40))
            }
            try #require(engine.status.decoration.title == ready)
            #expect(!engine.status.canAnswerDevice)
            #expect(!engine.status.showsDeviceAccess)
            engine.status.fixtureHardwareAccess = { type in type == .audio }
            engine.status.reserveCall = { true }
            let model = SitePanelModel()
            let surface = try #require(view as? ChromiumView)
            engine.status.location = .web(address, secure: true)
            engine.status.canAnswer = { true }
            model.attach(engine.status)
            defer { model.detach(engine.status) }
            for kind in ["down", "up"] {
                surface.send(ChromiumMessage.mouse) {
                    $0["kind"] = kind
                    $0["x"] = 40.0
                    $0["y"] = 40.0
                    $0["button"] = Int64(0)
                    $0["clicks"] = Int64(1)
                    $0["modifiers"] = Int64(0)
                }
            }
            for _ in 0..<100 where model.question == nil {
                try await Task.sleep(for: .milliseconds(40))
            }
            let prompt = try #require(model.question)
            #expect(prompt.request.resource == .microphone)
            #expect(prompt.request.site == address.authority)
            // The test window stays offscreen. Model the focus return after the native question.
            surface.send(ChromiumMessage.focus) { $0["value"] = true }
            model.answer(prompt, on: engine.status, allow: true)
            let expected = "Audio ready"
            for _ in 0..<300 where engine.status.decoration.title != expected {
                try await Task.sleep(for: .milliseconds(40))
            }
            #expect(engine.status.decoration.title == expected)
            for _ in 0..<100 where engine.status.showsDeviceAccess { try await Task.sleep(for: .milliseconds(40)) }
            #expect(!engine.status.showsDeviceAccess)
            withExtendedLifetime(policy) {}
        }

        /// Uses the real engine with simulated devices in a saved profile, where the bundled status script runs.
        ///
        /// A site that stops a test stream keeps its answer for that device, and one that changes devices keeps its page.
        @Test func changingDevicesKeepsThePage() async throws {
            let address = try #require(AddressInput.destination("https://plume-call.invalid/devices"))
            let space = DisposableProfiles.make()
            let storage = WebKitStorage()
            storage.engines.temporary = false
            let engine = ChromiumPage(
                storage: storage, space: space, restoration: PageRestoration(address: address, engine: .chromium))
            let policy = ScriptPolicy.preview(available: true, failure: nil)
            engine.status.scripts = policy
            engine.status.fixtureHardwareAccess = { _ in true }
            engine.status.reserveCall = { true }
            let rect = NSRect(x: 0, y: 0, width: 640, height: 480)
            let window = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
            let host = NSView(frame: rect)
            window.contentView = host
            let view = engine.open { _ in }
            view.frame = rect
            host.addSubview(view)
            view.layoutSubtreeIfNeeded()
            for _ in 0..<300 where engine.status.decoration.title != "Ready" && engine.status.failure == nil {
                try await Task.sleep(for: .milliseconds(40))
            }
            engine.status.location = .web(address, secure: true)
            engine.status.canAnswer = { true }
            let model = SitePanelModel()
            model.attach(engine.status)
            let surface = try #require(view as? ChromiumView)
            surface.send(ChromiumMessage.focus) { $0["value"] = true }
            for kind in ["down", "up"] {
                surface.send(ChromiumMessage.mouse) {
                    $0["kind"] = kind
                    $0["x"] = 40.0
                    $0["y"] = 40.0
                    $0["button"] = Int64(0)
                    $0["clicks"] = Int64(1)
                    $0["modifiers"] = Int64(0)
                }
            }
            var asked: [DeviceRequest.Resource] = []
            func finished() -> Bool {
                let title = engine.status.decoration.title ?? ""
                return title.hasPrefix("Devices") || title.hasPrefix("Stopped") || engine.status.failure != nil
            }
            for _ in 0..<900 where !finished() {
                if let prompt = model.question {
                    asked.append(prompt.request.resource)
                    model.answer(prompt, on: engine.status, allow: true)
                }
                try await Task.sleep(for: .milliseconds(20))
            }
            let title = engine.status.decoration.title
            let failure = engine.status.failure
            for _ in 0..<150 where engine.status.showsDeviceAccess { try await Task.sleep(for: .milliseconds(40)) }
            let ended = !engine.status.showsDeviceAccess
            model.detach(engine.status)
            engine.close()
            window.contentView = nil
            let erased = await DisposableProfiles.discard([space])
            #expect(failure == nil)
            // First nothing is allowed. A stopped camera test leaves its own answer only. Then both are allowed.
            #expect(title == "Devices prompt prompt prompt granted live granted granted")
            #expect(asked == [.camera, .microphone])
            #expect(ended && erased)
            withExtendedLifetime(policy) {}
        }
    }
#endif
