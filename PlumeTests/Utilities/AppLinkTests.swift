import Foundation
import Testing
@testable import Plume

/// Checks which app links may reach the native question, without opening any app.
@MainActor struct AppLinkTests {
    @Test(arguments: [
        "claude://", "claude://login/callback?code=abc", "mailto:someone@example.com", "zoommtg://example.com/join",
        "My-App+beta.2://open",
    ])
    func `A bounded custom scheme link is eligible`(text: String) throws {
        let link = try #require(AppLink(URL(string: text)))
        #expect(link.url.absoluteString == text)
        #expect(link.scheme == link.scheme.lowercased())
    }

    @Test(arguments: [
        "https://example.com", "http://example.com", "file:///etc/passwd", "javascript:alert(1)", "data:text/html,x",
        "about:blank", "blob:https://example.com/id", "ssh://example.com", "smb://server/share", "afp://server",
        "x-man-page://ls", "shortcuts://run-shortcut?name=x", "x-apple.systempreferences:com.apple.Passwords",
        "x-apple-helpviewer://x", "applescript://x", "vnc://host", "app://user:secret@host", "a://short",
        "1app://numeric-first", "plume://internal", "plume:play",
    ])
    func `Web, file, script, share, terminal and automation links stay excluded`(text: String) {
        #expect(AppLink(URL(string: text)) == nil)
    }

    #if os(macOS)
        /// A site could offer both an app and a link to it, so only an app that someone put in place may answer.
        @Test(arguments: [
            ("/Applications/Example.app", true), ("/Applications/Suite/Example.app", true),
            ("/System/Applications/Mail.app", true), ("/Users/\(NSUserName())/Applications/Example.app", true),
            ("/Users/\(NSUserName())/Downloads/Example.app", false), ("/Volumes/Example/Example.app", false),
            ("/Applications/../Volumes/Example.app", false), ("/private/tmp/Example.app", false),
        ])
        func `Only an installed app can open a link`(path: String, accepted: Bool) {
            #expect(AppHandler.installed(URL(filePath: path, directoryHint: .isDirectory)) == accepted)
        }
    #endif

    @Test func `An oversized link is excluded`() throws {
        let url = try #require(URL(string: "claude://x?" + String(repeating: "a", count: WebAddress.limit)))
        #expect(AppLink(url) == nil)
    }

    #if os(macOS)
        @Test func `Plume never offers itself as the handler`() async {
            #expect(await AppHandler.identify(Bundle.main.bundleURL) == nil)
        }
    #endif

    #if os(macOS)
        @Test func `An Apple app is identified by its platform signature`() async throws {
            let mail = URL(filePath: "/System/Applications/Mail.app", directoryHint: .isDirectory)
            try #require(FileManager.default.fileExists(atPath: mail.path(percentEncoded: false)))
            let handler = try #require(await AppHandler.identify(mail))
            #expect(handler.team == "Apple")
            #expect(handler.identifier == "com.apple.mail")
            #expect(!handler.name.isEmpty && handler.name.utf8.count <= 192)
        }
    #endif

    @Test func `A fresh click skips the pause and a held request waits for Review`() throws {
        let panels = PagePanels()
        var answers: [String?] = []
        panels.ask(site: "birds.example", kind: .appLink("Mail"), message: "com.apple.mail · Apple") {
            answers.append($0)
        }
        let first = try #require(panels.question)
        panels.finish(first, value: "")
        #expect(panels.pausing)
        panels.ask(site: "birds.example", kind: .appLink("Mail"), message: "m") { answers.append($0) }
        #expect(panels.question == nil)
        #expect(answers == ["", nil])
        panels.ask(site: "birds.example", kind: .appLink("Mail"), message: "m", clicked: true) { answers.append($0) }
        let second = try #require(panels.question)
        panels.finish(second, value: nil)

        var resumed = 0
        panels.hold(site: "birds.example", app: "Mail") { resumed += 1 }
        let held = try #require(panels.heldApp)
        panels.hold(site: "birds.example", app: "Notes") { resumed += 10 }
        let newer = try #require(panels.heldApp)
        #expect(newer.id != held.id)
        panels.review(held)
        #expect(resumed == 0 && panels.heldApp != nil)
        panels.review(newer)
        #expect(resumed == 10 && panels.heldApp == nil)
        panels.review(newer)
        #expect(resumed == 10)

        panels.hold(site: "birds.example", app: "Mail") { resumed += 100 }
        panels.cancel()
        #expect(panels.heldApp == nil)
        panels.hold(site: "birds.example", app: "Mail") { resumed += 100 }
        panels.dismissHeld()
        #expect(panels.heldApp == nil && resumed == 10)
    }
}
