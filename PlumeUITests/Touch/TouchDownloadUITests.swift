import CoreGraphics
import Foundation
import Testing
import XCUIAutomation

/// What a person sees when a download starts, ends or fails, and what a trusted site may do.
@MainActor @Suite(.serialized, .endsPlume) struct TouchDownloadUITests {
    /// Two downloads that the app plays, and two real files the page makes itself.
    private static let page = """
        <!doctype html><html lang=en><meta name=viewport content="width=device-width"><title>Birds</title>
        <style>:root{color-scheme:light dark}body{font:20px system-ui;margin:110px 20px 0}
        button{display:block;font-size:20px;margin:18px 0;padding:8px}</style>
        <main><button onclick="document.title='play one'">Long download</button>
        <button onclick="document.title='play fail'">Broken download</button>
        <button onclick="later('Bird count.csv')">Bird count</button>
        <button onclick="later('Bird tool.dmg')">Bird tool</button></main>
        <script>function later(name){setTimeout(()=>{const a=document.createElement('a');
        a.href=URL.createObjectURL(new Blob(['bird,count']));a.download=name;a.click()},1500)}</script></html>
        """

    private func launchPage(options: [String] = []) throws -> XCUIApplication {
        let app = try XCUIApplication.touchPlume(
            ["upload.example"], page: Self.page, options: ["-uitest-page-trusted", "-preview-arrival"] + options)
        try #require(app.webViews.firstMatch.buttons["Long download"].waitForExistence(timeout: 8))
        return app
    }

    private func value(_ element: XCUIElement, contains words: String, timeout: TimeInterval) -> Bool {
        let end = Date.now + timeout
        while Date.now < end {
            if element.exists, (element.value as? String)?.contains(words) == true { return true }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return false
    }

    /// The person asked how to type another address while a file is on its way.
    @Test func `A download has its own button and leaves the address free`() async throws {
        let app = try launchPage()
        let drop = app.buttons["downloadDrop"].firstMatch, address = app.siteButton("upload.example")
        #expect(!drop.exists)
        app.webViews.firstMatch.buttons["Long download"].tap()
        try #require(value(drop, contains: "Bird count 2026.pdf", timeout: 5))
        Attachment.record(app.screenshot().pngRepresentation, named: "Download starts.png")
        #expect(address.isHittable && app.tabsButton.isHittable)
        #expect(!drop.frame.intersects(address.frame) && !drop.frame.intersects(app.tabsButton.frame))
        #expect(app.windows.firstMatch.frame.contains(drop.frame))
        // Only the ring is left, and VoiceOver reads how far it is.
        #expect(value(drop, contains: "%", timeout: 5))
        // Its spring passes the final size once, so wait until two looks agree.
        var width = drop.frame.width
        let settled = Date.now + 4
        while Date.now < settled {
            try await Task.sleep(for: .milliseconds(300))
            let next = drop.frame.width
            if abs(next - width) < 0.5, next < 60 { break }
            width = next
        }
        #expect(abs(drop.frame.width - 44) < 1)
        address.tap()
        let field = app.textFields["Search or enter address"].firstMatch
        try #require(field.waitForExistence(timeout: 5))
        #expect(!drop.exists)
        field.typeText("nests.example")
        #expect(field.value as? String == "nests.example")
    }

    /// Beside a sidebar there is no Tabs button, so the file goes to the corner of the page.
    @Test func `In the sidebar style a download stands in the corner of the page`() async throws {
        let app = try launchPage()
        try app.openMore(over: "upload.example")
        let layout = app.buttons["Layout"].firstMatch, mac = app.buttons["Mac"].firstMatch
        // Only an iPad window with room for a sidebar offers it.
        guard app.windowSize.width >= 744, layout.exists else { return }
        layout.tap()
        if app.staticTexts["Address when open"].firstMatch.waitForExistence(timeout: 3) { return }
        try #require(mac.waitForExistence(timeout: 5))
        mac.tap()
        let hide = app.buttons["Hide sidebar"].firstMatch
        try #require(hide.waitForExistence(timeout: 8))
        let page = app.webViews.firstMatch, drop = app.buttons["downloadDrop"].firstMatch
        page.buttons["Long download"].tap()
        try #require(value(drop, contains: "Bird count 2026.pdf", timeout: 5))
        try await Task.sleep(for: .milliseconds(700))
        Attachment.record(app.screenshot().pngRepresentation, named: "Download starts, sidebar.png")
        #expect(drop.isHittable && drop.frame.minX > hide.frame.maxX)
        #expect(app.windows.firstMatch.frame.contains(drop.frame) && drop.frame.midX < page.frame.midX)
    }

    /// The button closes before a whole audit ends, so its size is compared here.
    @Test func `The words of a new download grow with the text size`() async throws {
        var heights: [CGFloat] = []
        for size in ["UICTContentSizeCategoryL", "UICTContentSizeCategoryAccessibilityXXXL"] {
            let app = try launchPage(options: ["-UIPreferredContentSizeCategoryName", size])
            app.webViews.firstMatch.buttons["Long download"].tap()
            let drop = app.buttons["downloadDrop"].firstMatch
            try #require(value(drop, contains: "Bird count 2026.pdf", timeout: 5))
            try await Task.sleep(for: .milliseconds(700))
            heights.append(drop.frame.height)
            #expect(app.windows.firstMatch.frame.contains(drop.frame))
            #expect(!drop.frame.intersects(app.siteButton("upload.example").frame))
            Attachment.record(app.screenshot().pngRepresentation, named: "Download starts, \(size).png")
            app.terminate()
        }
        #expect(heights[1] > heights[0] * 1.5, "\(heights)")
    }

    @Test func `A failed download says so and can be tried again`() async throws {
        let app = try launchPage()
        app.webViews.firstMatch.buttons["Broken download"].tap()
        let drop = app.buttons["downloadDrop"].firstMatch
        try #require(value(drop, contains: "Failed. Tap to retry", timeout: 9))
        Attachment.record(app.screenshot().pngRepresentation, named: "Download failed.png")
        drop.tap()
        let end = Date.now + 4
        while value(drop, contains: "Failed", timeout: 0.1), Date.now < end {}
        #expect((drop.value as? String)?.contains("Failed") != true)
    }

    @Test func `A trusted site saves its next file at once, but an app still asks`() async throws {
        let app = try launchPage()
        let site = app.webViews.firstMatch.buttons, question = app.staticTexts["Download this file?"].firstMatch
        let always = app.buttons["saveAlways"].firstMatch, drop = app.buttons["downloadDrop"].firstMatch
        site["Bird count"].tap()
        try #require(question.waitForExistence(timeout: 6))
        try #require(always.waitForExistence(timeout: 3))
        #expect(app.buttons["Cancel"].firstMatch.exists)
        #expect(app.buttons["saveOptions"].firstMatch.exists)
        Attachment.record(app.screenshot().pngRepresentation, named: "Download question.png")
        try app.auditTouchScreen(bar: ["upload.example"])
        always.tap()
        #expect(value(drop, contains: "Saved. Tap to open", timeout: 6))
        Attachment.record(app.screenshot().pngRepresentation, named: "Download saved.png")
        try #require(drop.waitForNonExistence(timeout: 8))

        site["Bird count"].tap()
        #expect(value(drop, contains: "Saved. Tap to open", timeout: 6))
        #expect(!question.exists)
        try #require(drop.waitForNonExistence(timeout: 8))

        site["Bird tool"].tap()
        try #require(question.waitForExistence(timeout: 6))
        #expect(!always.exists && app.buttons["Save"].firstMatch.exists)
        app.buttons["Cancel"].firstMatch.tap()
        #expect(question.waitForNonExistence(timeout: 4))
        #expect(!drop.waitForExistence(timeout: 2))
    }
}
