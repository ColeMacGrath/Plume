import Foundation
import JavaScriptCore
import Testing

@testable import Plume

/// Runs the engine's bundled device status script against pretend devices, without Chromium or hardware.
struct DeviceStatusTests {
    /// The parts of a page that the script needs. `answer` decides the next request.
    private static let page = """
        globalThis.self = globalThis; globalThis.top = globalThis; globalThis.isSecureContext = true;
        globalThis.location = {protocol: "https:"};
        globalThis.Event = class { constructor(type) { this.type = type; } };
        globalThis.PermissionStatus = class {
            constructor(name, native) { this.name = name; this.native = native; this.changes = 0; }
            get state() { return this.native; }
            dispatchEvent() { this.changes += 1; }
        };
        globalThis.answer = null; globalThis.native = "prompt"; globalThis.hide = null;
        globalThis.addEventListener = (name, action) => { if (name === "pagehide") hide = action; };
        const names = {microphone: "audio_capture", camera: "video_capture", geolocation: "geolocation"};
        globalThis.navigator = {
            mediaDevices: {getUserMedia(wanted) {
                if (answer) return Promise.reject({name: answer});
                return Promise.resolve({
                    getAudioTracks: () => wanted.audio ? [{}] : [], getVideoTracks: () => wanted.video ? [{}] : []});
            }},
            permissions: {query: wanted => Promise.resolve(new PermissionStatus(names[wanted.name], native))}
        };
        """
    /// Keeps the statuses alive and gives them short names.
    private static let queries = """
        navigator.permissions.query({name: "microphone"}).then(status => { globalThis.mic = status; });
        navigator.permissions.query({name: "camera"}).then(status => { globalThis.cam = status; });
        """

    /// Loads the exact script that the built engine ships.
    ///
    /// - Parameters:
    ///   - setup: Script that changes the pretend page first.
    ///   - queries: Whether to ask for both statuses.
    /// - Returns: The page after the script ran.
    /// - Throws: An error when the built app has no such script.
    private func open(_ setup: String = "", queries: Bool = true) throws -> JSContext {
        let script = Bundle.main.bundleURL.appending(
            path: "Contents/XPCServices/PlumeEngine.xpc/Contents/Helpers/Plume Engine.app"
                + "/Contents/Resources/Preview.bundle/microphone.js")
        let context = try #require(JSContext())
        context.exceptionHandler = { _, error in Issue.record("Script error: \(error?.toString() ?? "unknown")") }
        context.evaluateScript(Self.page + setup)
        context.evaluateScript(try String(contentsOf: script, encoding: .utf8))
        if queries { context.evaluateScript(Self.queries) }
        return context
    }

    private func ask(_ context: JSContext, _ devices: String, refusal: String? = nil) {
        context.evaluateScript("answer = \(refusal.map { "'\($0)'" } ?? "null")")
        context.evaluateScript("navigator.mediaDevices.getUserMedia({\(devices)}).catch(() => {})")
    }

    private func states(_ context: JSContext) -> String? {
        context.evaluateScript("mic.state + ' ' + cam.state").toString()
    }

    @Test(arguments: [
        ("audio: true", "granted prompt"), ("video: true", "prompt granted"),
        ("audio: true, video: true", "granted granted"),
    ])
    func `An approved device stays allowed without a live track, and only that device`(
        devices: String, expected: String
    ) throws {
        let context = try open()
        #expect(states(context) == "prompt prompt")
        // The pretend stream has no live track, as after a site stops its test stream.
        ask(context, devices)
        #expect(states(context) == expected)
        // A status asked for later agrees with the earlier one.
        context.evaluateScript(Self.queries)
        #expect(states(context) == expected)
    }

    @Test func `Each change is announced once and only for its own device`() throws {
        let context = try open()
        ask(context, "audio: true")
        ask(context, "audio: true")
        #expect(context.evaluateScript("mic.changes").toInt32() == 1)
        #expect(context.evaluateScript("cam.changes").toInt32() == 0)
    }

    @Test(arguments: [
        ("audio: true", "NotAllowedError", "prompt granted"), ("video: true", "NotAllowedError", "granted prompt"),
        ("audio: true, video: true", "NotAllowedError", "granted granted"),
        ("audio: true", "NotFoundError", "granted granted"),
    ])
    func `Only a refusal of one device alone takes back its status`(
        devices: String, refusal: String, expected: String
    ) throws {
        let context = try open()
        ask(context, "audio: true, video: true")
        ask(context, devices, refusal: refusal)
        #expect(states(context) == expected)
    }

    @Test func `A denial by Chromium always wins`() throws {
        let context = try open("native = 'denied';")
        ask(context, "audio: true, video: true")
        #expect(states(context) == "denied denied")
        #expect(context.evaluateScript("mic.changes + cam.changes").toInt32() == 0)
    }

    @Test func `Moving the camera and other permissions keep Chromium’s own answer`() throws {
        let context = try open()
        ask(context, "audio: true, video: true")
        context.evaluateScript(
            """
            navigator.permissions.query({name: "camera", panTiltZoom: true})
                .then(status => { globalThis.move = status; });
            navigator.permissions.query({name: "geolocation"}).then(status => { globalThis.place = status; });
            """)
        #expect(context.evaluateScript("move.state + ' ' + place.state").toString() == "prompt prompt")
    }

    @Test func `Leaving the page forgets both devices`() throws {
        let context = try open()
        ask(context, "audio: true, video: true")
        context.evaluateScript("hide()")
        #expect(states(context) == "prompt prompt")
    }

    @Test(arguments: ["globalThis.top = {};", "isSecureContext = false;", "location.protocol = 'http:';"])
    func `Frames and insecure pages stay untouched`(setup: String) throws {
        let context = try open(setup + "globalThis.original = navigator.mediaDevices.getUserMedia;", queries: false)
        #expect(context.evaluateScript("navigator.mediaDevices.getUserMedia === original").toBool())
    }
}
