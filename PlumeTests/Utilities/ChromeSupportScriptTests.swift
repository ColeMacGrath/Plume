import Foundation
import JavaScriptCore
import Testing

@testable import Plume

/// Runs the script that Plume adds to Chrome extensions with a pretend browser around it.
struct ChromeSupportScriptTests {
    private let context: JSContext

    /// - Throws: When the script is missing or doesn’t run.
    init() throws {
        context = try #require(JSContext())
        let file = try #require(Bundle.main.url(forResource: "plume-support", withExtension: "js"))
        context.evaluateScript(
            """
            var asked = [], replies = {}, timers = [], warnings = [];
            var console = {warn: text => warnings.push(text), error() {}};
            var setTimeout = (work, wait) => timers.push(wait), location = {href: 'page', origin: 'x'};
            var fetch = async (url, {body}) => {
              const method = url.split('/').pop(), values = JSON.parse(body);
              asked.push([method, values]);
              return {json: async () => typeof replies[method] === 'function' ? replies[method](values)
                : replies[method] ?? {}};
            };
            class BroadcastChannel { postMessage() {} }
            const names = ['tabs', 'windows', 'action', 'contextMenus', 'commands', 'permissions'];
            var chrome = Object.fromEntries(names.map(name => [name, {}]));
            chrome.runtime = {id: 'x', getManifest: () => ({plume: {privacy: true}})};
            chrome.action.setTitle = async () => {};
            replies.tabs = {value: {current: 1, windows: [{id: 1}, {id: 2}],
              tabs: [{id: 7, windowId: 1}, {id: 8, windowId: 2}, {id: 9, windowId: 2}]}};
            replies['tabs.get'] = ([id]) => ({value: {id: id ?? 7}});
            var outcome = work => {
              asked = [];
              const result = {};
              work().then(value => { result.value = value; }, error => { result.error = error.message; });
              return result;
            };
            """)
        context.evaluateScript(try String(contentsOf: file, encoding: .utf8))
        try #require(context.exception == nil)
    }

    /// Runs a call.
    ///
    /// Its promises settle before this returns.
    private func run(_ call: String) throws -> (value: Any?, error: String?, asked: [String]) {
        let result = try #require(context.evaluateScript("var last = outcome(async () => \(call)); last"))
        let asked = context.evaluateScript("JSON.stringify(asked)").toString() ?? "[]"
        let calls = try JSONSerialization.jsonObject(with: Data(asked.utf8)) as? [[Any]] ?? []
        let error = result.forProperty("error")
        return (
            result.forProperty("value").toObject(), error?.isUndefined == false ? error?.toString() : nil,
            try calls.map { call in
                let values = try JSONSerialization.data(withJSONObject: call[1])
                return "\(call[0]) \(String(decoding: values, as: UTF8.self))"
            }
        )
    }

    @Test func `Closing a window never names the tabs inside it`() throws {
        #expect(try run("chrome.windows.remove(1)").asked == ["windows.remove [1]"])
    }

    @Test func `A picture keeps the window it was asked for`() throws {
        #expect(try run("chrome.tabs.captureVisibleTab(4, {format: 'png'})").asked.first?.hasSuffix(",4]") == true)
        #expect(try run("chrome.tabs.captureVisibleTab({format: 'png'})").asked.first?.hasSuffix(",null]") == true)
        #expect(try run("chrome.tabs.captureVisibleTab()").asked == ["tabs.captureVisibleTab [{},null]"])
    }

    @Test func `One tab costs one short question`() throws {
        #expect(try run("chrome.tabs.get(8)").asked == ["tabs.get [8]"])
        #expect(try run("chrome.tabs.reload()").asked == ["tabs.get [null]", "tabs.reload [7]"])
    }

    @Test(arguments: [
        "chrome.windows.update(1, {width: 200})", "chrome.windows.update(1, {focused: true, state: 'minimized'})",
        "chrome.windows.update(1, {focused: false})", "chrome.tabs.update(7, {muted: true})",
        "chrome.tabs.move(7, {index: 0})", "chrome.tabs.duplicate(7)", "chrome.windows.create({incognito: true})",
        "chrome.tabs.onUpdated.addListener(() => {}, {urls: []})",
        "chrome.privacy.network.networkPredictionEnabled.set({value: false})",
        "chrome.privacy.websites.referrersEnabled.clear({})",
    ])
    func `What Plume can’t do is an error and changes nothing`(call: String) throws {
        let result = try run(call)
        #expect(result.error != nil)
        #expect(!result.asked.contains { $0.contains("focus") || $0.contains("update") || $0.contains("create") })
    }

    @Test func `An older callback finds the refusal too`() throws {
        context.evaluateScript(
            "var heard; chrome.privacy.network.networkPredictionEnabled.set({value: false}, () => { heard = chrome.runtime.lastError?.message; })"
        )
        #expect(context.evaluateScript("heard").toString().contains("controlled"))
    }

    @Test func `Each window lists its own tabs`() throws {
        let result = try run("chrome.windows.getAll({populate: true})")
        let windows = try #require(result.value as? [[String: Any]])
        #expect(windows.map { ($0["tabs"] as? [Any])?.count } == [1, 2])
    }

    @Test func `A list of events that didn’t arrive is sent again, but not for ever`() throws {
        context.evaluateScript("replies.listen = {error: 'busy'}; chrome.tabs.onUpdated.addListener(() => {})")
        #expect(context.evaluateScript("timers.length").toInt32() == 1)
        #expect(try run("chrome.action.setTitle({title: 'x'})").error == nil)
    }
}
