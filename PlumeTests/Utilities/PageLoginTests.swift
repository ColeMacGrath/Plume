import CryptoKit
import Foundation
import Testing
import WebKit
@testable import Plume

/// Checks which fields offer a login, and when Plume offers to save one.
///
/// Every page and login is made up.
@MainActor @Suite(.serialized) struct PageLoginTests {
    private nonisolated struct Sample: CustomTestStringConvertible, Sendable {
        let testDescription: String
        let html: String
        /// Whether the login has a name and a password, or nil when nothing may be offered.
        let found: [Bool]?
    }

    private nonisolated static let samples = [
        Sample(
            testDescription: "ordinary login",
            html: "<form><input name=a><input type=password autofocus></form>", found: [true, true]),
        Sample(
            testDescription: "name in a login",
            html: "<form><input type=email autofocus><input type=password></form>", found: [true, true]),
        Sample(
            testDescription: "password alone",
            html: "<input type=password autocomplete=current-password autofocus>", found: [false, true]),
        Sample(testDescription: "name step", html: "<input autocomplete=username autofocus>", found: [true, false]),
        Sample(
            testDescription: "inside a component",
            html: "<div><template shadowrootmode=open><input type=password autofocus></template></div>",
            found: [false, true]),
        Sample(testDescription: "search", html: "<input type=search autofocus><input type=password>", found: nil),
        Sample(testDescription: "plain text", html: "<input name=city autofocus>", found: nil),
        Sample(testDescription: "email for news", html: "<input type=email autocomplete=email autofocus>", found: nil),
        Sample(testDescription: "note", html: "<textarea autofocus></textarea><input type=password>", found: nil),
        Sample(
            testDescription: "new account",
            html: "<form><input><input type=password autofocus><input type=password></form>", found: nil),
        Sample(
            testDescription: "named new password",
            html: "<input type=password autocomplete=new-password autofocus>", found: nil),
        Sample(
            testDescription: "long sign-up",
            html: "<form><input><input><input><input type=password autofocus></form>", found: nil),
        Sample(testDescription: "code", html: "<input autocomplete=one-time-code autofocus>", found: nil),
        Sample(testDescription: "card code", html: "<input type=password autocomplete=cc-csc autofocus>", found: nil),
        Sample(testDescription: "hidden", html: "<input type=password style='opacity:0' autofocus>", found: nil),
        Sample(
            testDescription: "faint parent",
            html: "<form style='opacity:.1'><input><input type=password autofocus></form>", found: nil),
        Sample(
            testDescription: "invisible password beside a name",
            html: "<form><input autofocus><div style='opacity:.05'><input type=password></div></form>", found: nil),
        Sample(
            testDescription: "clipped away",
            html: "<input type=password style='clip-path:inset(50%)' autofocus>", found: nil),
        Sample(
            testDescription: "clipped parent",
            html: "<form><input autofocus><div style='clip-path:inset(100%)'><input type=password></div></form>",
            found: nil),
        Sample(
            testDescription: "faded by a filter",
            html: "<form style='filter:opacity(0.02)'><input type=password autofocus></form>", found: nil),
        Sample(
            testDescription: "outside the page",
            html: "<input type=password style='position:absolute;left:-900px' autofocus>", found: nil),
        Sample(
            testDescription: "under a picture",
            html: "<input type=password autofocus><div style='position:fixed;inset:0;background:teal'></div>",
            found: nil),
        Sample(
            testDescription: "label on top",
            html: "<label style='position:relative'><input type=password autofocus>"
                + "<span style='position:absolute;inset:0'>Password</span></label>", found: [false, true]),
        Sample(
            testDescription: "further down the page",
            html: "<form><input autofocus><p style='height:900px'><input type=password></form>", found: [true, true]),
        Sample(
            testDescription: "tiny", html: "<input type=password style='width:2px;padding:0' autofocus>", found: nil),
    ]

    private func load(_ html: String) async throws -> WKWebView {
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        view.loadHTMLString("<!doctype html><title>Page</title>" + html, baseURL: URL(string: "https://birds.example/"))
        let deadline = ContinuousClock.now + .seconds(6)
        while view.isLoading, .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(!view.isLoading)
        _ = try await view.evaluateJavaScript(
            """
            (() => { const root = document.querySelector('div')?.shadowRoot || document;
            root.querySelector('[autofocus]').focus(); return true; })()
            """)
        return view
    }

    @Test(arguments: samples)
    private func offersOnlyLogins(sample: Sample) async throws {
        let view = try await load(sample.html)
        // The test has no person to click, so it supplies the activation itself.
        let rules = LoginFields.rules.replacing("navigator.userActivation.isActive", with: "true")
        let found = try await view.callAsyncJavaScript(
            "return \(rules).find()", arguments: [:], in: nil, contentWorld: .defaultClient)
        #expect((found as? [NSNumber])?.suffix(2).map(\.boolValue) == sample.found)
    }

    @Test(
        arguments: [
            ("<form><input value=robin><input type=password value=wren autofocus></form>", ["robin", "wren"]),
            (
                "<form><input value=robin><input type=password value=wren autofocus><input type=password value=wren></form>",
                ["robin", "wren"]
            ),
            (
                "<form><input type=password autocomplete=current-password value=old autofocus>"
                    + "<input type=password value=wren><input type=password value=wren></form>", ["", "wren"]
            ),
            (
                "<form><input value=robin><input type=password value=wren autofocus><input type=password value=owl></form>",
                nil
            ),
            ("<form><input value=robin autofocus><input type=password></form>", nil),
            ("<input autocomplete=username value=robin autofocus>", ["robin", ""]),
            ("<form><input value=robin><input type=password autocomplete=cc-csc value=123 autofocus></form>", nil),
        ] as [(String, [String]?)])
    func readsSubmittedLogin(html: String, typed: [String]?) async throws {
        let view = try await load(html)
        let found = try await view.callAsyncJavaScript(
            "return \(LoginFields.rules).collect()", arguments: [:], in: nil, contentWorld: .defaultClient)
        #expect(found as? [String] == typed.map { $0 + ["https://birds.example"] })
    }

    @Test func fillsOnlyTheChosenOrigin() async throws {
        let view = try await load("<form><input><input type=password autofocus></form>")
        func fill(_ origin: String) async throws -> Bool? {
            try await view.callAsyncJavaScript(
                "return rules.fill('robin', 'marsh wren', origin)", arguments: ["origin": origin],
                in: nil, contentWorld: .defaultClient) as? Bool
        }
        try await keepRules(in: view)
        // Nothing was offered yet.
        #expect(try await fill("https://birds.example") == false)
        try await find(in: view)
        let values = "[...document.querySelectorAll('input')].map(field => field.value).join('|')"
        #expect(try await fill("https://stars.example") == false)
        #expect(try await view.evaluateJavaScript(values) as? String == "|")
        #expect(try await fill("https://birds.example") == true)
        #expect(try await view.evaluateJavaScript(values) as? String == "robin|marsh wren")
    }

    private func keepRules(in view: WKWebView) async throws {
        let rules = LoginFields.rules.replacing("navigator.userActivation.isActive", with: "true")
        _ = try await view.callAsyncJavaScript(
            "globalThis.rules = \(rules)", arguments: [:], in: nil, contentWorld: .defaultClient)
    }

    private func find(in view: WKWebView) async throws {
        let found = try await view.callAsyncJavaScript(
            "return rules.find()", arguments: [:], in: nil, contentWorld: .defaultClient)
        try #require(found is [NSNumber])
    }

    /// While the person confirms with Touch ID, the page can put another field in place of the one they saw.
    @Test(
        arguments: [
            "secret.replaceWith(secret.cloneNode())", "secret.style.opacity = 0", "secret.type = 'text'",
            "form.append(secret.cloneNode())",
        ])
    func refusesChangedFields(change: String) async throws {
        let view = try await load("<form><input autofocus><input type=password></form>")
        try await keepRules(in: view)
        try await find(in: view)
        _ = try await view.evaluateJavaScript(
            "(() => { const form = document.forms[0], secret = form.elements[1]; \(change); return true; })()")
        let filled = try await view.callAsyncJavaScript(
            "return rules.fill('robin', 'marsh wren', location.origin)", arguments: [:], in: nil,
            contentWorld: .defaultClient)
        #expect(filled as? Bool == false)
        let values = try await view.evaluateJavaScript(
            "[...document.querySelectorAll('input')].map(field => field.value).join('')")
        #expect(values as? String == "")
    }

    // MARK: Decisions

    private final class Page {
        let status = PageNavigation()
        let storage = WebKitStorage(preview: UUID())
        var filled: [String] = []
        var asks = false

        init() throws {
            let address = try #require(AddressInput.destination("birds.example"))
            status.privacyStore = storage
            status.location = .web(address, secure: true)
            status.canAnswer = { true }
            status.login.fill = { [weak self] name, password, origin in
                self?.filled = [name, password, origin]
                return true
            }
            status.login.showsPassword = { [weak self] in self?.asks }
        }
    }

    private func wait(_ ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(6)
        while !ready(), .now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(ready())
    }

    private var field: LoginField? { LoginField(x: 10, y: 10, width: 200, height: 24, named: true, secret: true) }

    @Test func fillsPickedLogin() async throws {
        let page = try Page()
        let login = page.status.login
        let vault = try #require(page.storage.logins)
        #expect(await vault.save("marsh wren", name: "robin", site: "birds.example"))
        #expect(await vault.save("night heron", name: "owl", site: "stars.example"))
        login.offer(field)
        #expect(login.matches.map(\.name) == ["robin"])
        #expect(!login.confirm())
        login.move(1)
        // Return pressed for the page, just as the list appears, chooses nothing.
        #expect(login.confirm() && login.field != nil)
        try await Task.sleep(for: Theme.answerDelay)
        #expect(login.confirm() && login.field == nil)
        try await wait { !page.filled.isEmpty }
        #expect(page.filled == ["robin", "marsh wren", "https://birds.example"])

        // A page that moves on while the person decides gets nothing.
        page.filled = []
        login.offer(field)
        login.use(try #require(login.matches.first))
        page.status.replacedDocument()
        try await Task.sleep(for: .milliseconds(200))
        #expect(page.filled.isEmpty)
    }

    @Test func fillsFromNativeCard() async throws {
        let page = try Page()
        let login = page.status.login
        login.offer(field)
        login.choose()
        let question = try #require(page.status.panels.question)
        #expect(question.kind == .fill(name: true, password: true) && login.field == nil)
        page.status.panels.finish(question, value: "robin\nmarsh wren")
        try await wait { !page.filled.isEmpty }
        #expect(page.filled == ["robin", "marsh wren", "https://birds.example"])

        login.offer(field)
        login.choose()
        page.filled = []
        page.status.panels.finish(try #require(page.status.panels.question), value: nil)
        try await Task.sleep(for: .milliseconds(100))
        #expect(page.filled.isEmpty)
    }

    @Test func offersNothingWithoutVerifiedPage() throws {
        let page = try Page()
        let address = try #require(AddressInput.destination("birds.example"))
        page.status.canAnswer = { false }
        page.status.login.offer(field)
        #expect(page.status.login.field == nil)
        page.status.canAnswer = { true }
        page.status.location = .web(address, secure: false)
        page.status.login.offer(field)
        #expect(page.status.login.field == nil)
    }

    /// A refused password must not be offered, and a declined one must not stay in memory.
    @Test func offersToSaveOnlyAcceptedLogin() async throws {
        let page = try Page()
        let login = page.status.login
        let vault = try #require(page.storage.logins)
        login.submitted(name: "robin", password: "marsh wren", origin: "https://stars.example")
        page.asks = true
        login.submitted(name: "robin", password: "marsh wren", origin: "https://birds.example")
        try await Task.sleep(for: .milliseconds(100))
        login.finished()
        try await Task.sleep(for: .milliseconds(800))
        #expect(login.draft == nil)
        page.asks = false
        login.finished()
        try await wait { login.draft != nil }
        let draft = try #require(login.draft)
        #expect(draft.site == "birds.example" && draft.name == "robin" && !draft.known && vault.logins.isEmpty)
        login.save(draft)
        try await wait { login.draft == nil }
        #expect(vault.logins.map(\.name) == ["robin"])

        // The name came one page earlier.
        login.submitted(name: "wren", password: "", origin: "https://birds.example")
        login.submitted(name: "", password: "night heron", origin: "https://birds.example")
        try await Task.sleep(for: .milliseconds(100))
        login.finished()
        try await wait { login.draft != nil }
        let second = try #require(login.draft)
        #expect(second.name == "wren")
        login.never(second)
        try await wait { !vault.mayOffer("birds.example") }
        #expect(login.draft == nil && vault.logins.count == 1)
    }

    /// The saved logins open in the background.
    ///
    /// What happens meanwhile counts.
    @Test func `A login that was dropped or replaced before the vault opened is never offered`() async throws {
        let page = try Page()
        let login = page.status.login
        login.submitted(name: "robin", password: "marsh wren", origin: "https://birds.example")
        login.forget()
        try await Task.sleep(for: .milliseconds(100))
        login.finished()
        try await Task.sleep(for: .milliseconds(400))
        #expect(login.draft == nil)
        login.submitted(name: "robin", password: "marsh wren", origin: "https://birds.example")
        login.submitted(name: "owl", password: "night heron", origin: "https://birds.example")
        try await Task.sleep(for: .milliseconds(100))
        login.finished()
        try await wait { login.draft != nil }
        #expect(login.draft?.name == "owl" && login.draft?.password == "night heron")
    }

    /// Plume asks again when it couldn't remember the choice, instead of dropping it in silence.
    @Test func keepsOfferWhenRefusalFails() async throws {
        let page = try Page()
        let login = page.status.login
        let vault = try #require(page.storage.logins)
        await vault.prepare()
        for index in 0..<LoginFile.refusals { #expect(await vault.offer(false, on: "site\(index).example")) }
        login.submitted(name: "robin", password: "marsh wren", origin: "https://birds.example")
        try await Task.sleep(for: .milliseconds(100))
        login.finished()
        try await wait { login.draft != nil }
        login.never(try #require(login.draft))
        try await wait { login.unsaved }
        #expect(login.draft?.site == "birds.example" && vault.never.count == LoginFile.refusals)
        login.forget()
        #expect(login.draft == nil && !login.unsaved)
    }
}
