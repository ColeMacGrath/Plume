import Foundation
import Testing
import WebKit
import XPC
@testable import Plume

#if os(macOS)
    import AppKit
#endif

/// Uses isolated scripts on simulated content to exercise WebKit's actual dialog callbacks.
///
/// Staggers WebKit launches while other suites run under the sanitizers.
@Suite(.serialized)
@MainActor struct WebsiteMessageTests {
    #if !PLUME_STORE
        /// Large values are kept only for the message that needs them.
        @Test func `Chromium messages have limits of their own`() throws {
            func event(_ operation: String, text: Int = 0, picture: Int = 0) -> ChromiumEvent {
                var message = XPCDictionary()
                message[ChromiumMessage.operation] = operation
                message["text"] = String(repeating: "a", count: text)
                if picture > 0 {
                    message.withUnsafeUnderlyingDictionary {
                        unsafe xpc_dictionary_set_data($0, "picture", [UInt8](repeating: 1, count: picture), picture)
                    }
                }
                return ChromiumEvent(ChromiumSnapshot(message))
            }
            let largest = PasskeyRequest.largest
            // A passkey question with many saved passkeys is longer than any other text.
            #expect(event(ChromiumMessage.passkey, text: largest).string("text", limit: largest)?.utf8.count == largest)
            #expect(event(ChromiumMessage.passkey, text: largest + 1).string("text", limit: .max) == nil)
            #expect(event(ChromiumMessage.menu, text: ChromiumMessage.text).string("text", limit: .max) != nil)
            #expect(event(ChromiumMessage.menu, text: ChromiumMessage.text + 1).string("text", limit: .max) == nil)
            #expect(event(ChromiumMessage.copyImage, picture: 64).picture?.count == 64)
            #expect(event(ChromiumMessage.drag, picture: 64).picture?.count == 64)
            #expect(event(ChromiumMessage.menu, picture: 64).picture == nil)
        }
    #endif

    /// Another app names the files it promised, so only its own new files may be read.
    @Test func `Promised files count only inside their folder`() throws {
        let folder = try SessionDirectory(upload: UUID().uuidString)
        let outside = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try Data("other".utf8).write(to: outside)
        defer { try? FileManager.default.removeItem(at: outside) }
        let file = folder.url.appending(path: "notes.txt")
        try Data("mine".utf8).write(to: file)
        let link = folder.url.appending(path: "link.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        let inner = folder.url.appending(path: "inner", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: false)
        try Data("deep".utf8).write(to: inner.appending(path: "deep.txt"))
        #expect(folder.holds(file))
        #expect(!folder.holds(link))
        #expect(!folder.holds(outside))
        #expect(!folder.holds(inner))
        #expect(!folder.holds(inner.appending(path: "deep.txt")))
        #expect(!folder.holds(folder.url.appending(path: "../" + outside.lastPathComponent)))
        #expect(!folder.holds(folder.url.appending(path: ".plume-session")))
        #expect(!folder.holds(folder.url.appending(path: "missing.txt")))
    }

    @Test(arguments: [
        "<p>Article</p>", "<input type=password>", "<textarea></textarea>",
        "<div contenteditable></div>", "<iframe></iframe>", "<input autocomplete=cc-number>",
        "<input type=hidden autocomplete='section-order billing cc-number'>",
        "<input type=hidden autocomplete='section-signin one-time-code'>",
        "<input type=hidden autocomplete='username webauthn'>",
        "<input type=hidden autocomplete='USERNAME'>",
        "<input type=search autocomplete='section-order billing cc-number'>",
        "<input type=search autocomplete='section-signin one-time-code'>",
        "<input type=search autocomplete='username webauthn'>",
        "<input type=search autocomplete='USERNAME'>",
        "<input autocomplete=one-time-code>", "<div><template shadowrootmode=open><input></template></div>",
        "<div><template shadowrootmode=closed><input type=password></template></div>",
        "<p>Notes</p><section><template shadowrootmode=closed>Private</template></section>",
    ])
    func `Only an unedited article may provide a visible card`(html: String) async throws {
        let edits = PageEdits()
        let configuration = WKWebViewConfiguration()
        edits.install(in: configuration.userContentController)
        let view = WKWebView(frame: .zero, configuration: configuration)
        edits.attach(view)
        defer { edits.detach() }
        view.loadHTMLString(html, baseURL: nil)
        let deadline = ContinuousClock.now + .seconds(6)
        while view.isLoading && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(!view.isLoading)
        if #available(macOS 27, *) {
            #expect(await edits.allowsPicture(view) == (html == "<p>Article</p>"))
        } else {
            #expect(await !edits.allowsPicture(view))
        }
        edits.detach()
        #expect(await !edits.allowsPicture(view))
    }

    #if os(macOS)
        /// A receipt may ask to print once by itself.
        ///
        /// Repeating it needs a click, and the page sees no Plume channel. A page counts as hidden until its window is on
        /// screen, so a request made before that waits instead of getting lost.
        @Test(arguments: [true, false]) func websitePrintRequest(shown: Bool) async throws {
            let button = PagePrintButton()
            let configuration = WKWebViewConfiguration()
            button.install(in: configuration.userContentController)
            let rect = NSRect(x: 0, y: 0, width: 320, height: 240)
            let view = WKWebView(frame: rect, configuration: configuration)
            let window = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            // Other tests open windows at the same time, and a covered page counts as hidden.
            window.level = .floating
            if shown { window.orderFrontRegardless() }
            button.attach(view)
            defer {
                button.detach()
                window.close()
            }
            var requests = 0
            var early = false
            button.requested = { [weak view] in
                requests += 1
                if view?.isLoading != false { early = true }
            }
            // plume-allow: JavaScript in an offline page asks for the print panel.
            let html =
                "<p>Receipt</p><script>print(); print()</script><iframe srcdoc='<script>print()</script>'></iframe>"
            view.loadHTMLString(html, baseURL: nil)
            let deadline = ContinuousClock.now + .seconds(6)
            while view.isLoading && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
            try #require(!view.isLoading)
            if !shown { #expect(requests == 0, "A hidden page must not open the panel") }
            button.finished()
            if !shown {
                try await Task.sleep(for: .milliseconds(200))
                #expect(requests == 0, "A hidden page must not open the panel")
                window.orderFrontRegardless()
            }
            while requests == 0 && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
            #expect(requests == 1)
            // The request can arrive just after loading ends, before this test calls finished, and is allowed then.
            #expect(!early, "A page still loading must not open the panel")
            // plume-allow: JavaScript checks what a website can see of the print function.
            let shape = "print(); print.name + typeof print + typeof window.webkit"
            #expect(try await view.evaluateJavaScript(shape) as? String == "printfunctionundefined")
            try await Task.sleep(for: .milliseconds(200))
            #expect(requests == 1)
            button.committed()
            button.finished()
            #expect(requests == 1)
        }
    #endif

    @Test(arguments: [
        ("<div><template shadowrootmode=open>Article</template></div>", true),
        ("<div><template shadowrootmode=closed>Article</template></div>", true),
        ("<div contenteditable=true role=textbox><br></div>", true),
        ("<input type=text placeholder=Filter>", true),
        ("<input type=text placeholder=Filter value=Draft>", false),
        ("<input hidden type=file>", true),
        ("<input hidden type=email>", false),
        ("<input placeholder=Number autocomplete=cc-number>", false),
        ("<iframe sandbox style='visibility:hidden'></iframe>", false),
        ("<input type=submit>", true),
        ("<input type=checkbox><input type=radio><input type=range>", true),
        ("<input type=checkbox autocomplete=username>", false),
        ("<select><option>Language</option></select>", true),
        ("<select autocomplete=cc-exp-month></select>", false),
        ("<div contenteditable=false>Menu</div>", true),
        ("<div contenteditable=true role=textbox></div>", true),
        ("<div contenteditable=true role=textbox>Draft</div>", false),
        ("<div contenteditable=true><div contenteditable=false>Draft</div></div>", false),
        ("<iframe></iframe>", true),
        ("<form role=search><input name=search_query type=text autocomplete=off></form>", false),
        ("<textarea role=combobox name=q autocomplete=off></textarea>", false),
        ("<input role=searchbox>", false),
        ("<input type=search>", false),
        ("<input type=search placeholder=Search>", true),
        ("<input type=search placeholder=Search value=Private>", false),
        ("<div><template shadowrootmode=closed><input name=q><input type=password></template></div>", false),
        ("<input type=text name=q autocomplete=email>", false),
        ("<input type=text name=q contenteditable>", false),
        ("<input type=password name=q role=searchbox>", false),
        ("<input name=q autocomplete='billing cc-number'>", false),
        ("<textarea role=combobox name=q autocomplete=username></textarea>", false),
        ("<input name=q autocomplete='one-time-code'>", false),
        ("<input type=email role=searchbox>", false),
        ("<input type=text>", false),
        ("<textarea role=combobox></textarea>", false),
        ("<div hidden><iframe sandbox srcdoc='Hidden'></iframe></div>", false),
        ("<iframe sandbox width=0 height=0 frameborder=0></iframe>", false),
        ("<iframe sandbox width=1 height=1 frameborder=0></iframe>", false),
        ("<iframe sandbox style='transform:scale(0)'></iframe>", false),
        ("<iframe hidden style='display:block' sandbox srcdoc='Visible'></iframe>", false),
        ("<iframe style='opacity:0' sandbox srcdoc='Transparent'></iframe>", false),
        ("<div hidden><input type=password></div>", false),
        ("<iframe srcdoc='Article'></iframe>", true),
        ("<iframe sandbox srcdoc='Article'></iframe>", false),
        ("<iframe srcdoc='<input type=password>'></iframe>", false),
        ("<div><template shadowrootmode=closed><input type=password></template></div>", false),
        ("<div><template shadowrootmode=open><input type=hidden autocomplete=username></template></div>", false),
        ("<div><template shadowrootmode=closed><textarea></textarea></template></div>", false),
        ("<div role=textbox></div>", false),
        ("<div>" + String(repeating: "<i></i>", count: 12000) + "</div>", false),
    ])
    func sidebarComponents(html: String, safe: Bool) async throws {
        let edits = PageEdits()
        let configuration = WKWebViewConfiguration()
        edits.install(in: configuration.userContentController)
        let view = WKWebView(frame: .zero, configuration: configuration)
        edits.attach(view)
        defer { edits.detach() }
        view.loadHTMLString(html, baseURL: nil)
        let deadline = ContinuousClock.now + .seconds(6)
        while view.isLoading && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(!view.isLoading)
        let allowed = await edits.allowsPicture(view, sidebar: true)
        if #available(macOS 27, *) { #expect(allowed == safe) } else { #expect(!allowed) }
        if safe { #expect(await !edits.allowsPicture(view)) }
        edits.detach()
        #expect(await !edits.allowsPicture(view, sidebar: true))
    }

    #if os(macOS)
        @Test(arguments: [false, true])
        func `A temporary card contains actual freshly rendered pixels only for a safe page`(sensitive: Bool)
            async throws
        {
            let address = try #require(AddressInput.destination("picture.example/"))
            let html = """
                <!doctype html><meta name="color-scheme" content="light dark">
                <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'">
                <style>html { background: #f000f0; }</style>
                <header><form role="search"><input name="search_query" type="text" autocomplete="off" placeholder="Search"></form></header>
                <nav><input type=checkbox><div contenteditable=false>Menu</div></nav>
                <video muted controls></video><input type=range>
                <iframe srcdoc="Offline"></iframe>
                \(sensitive ? "<input type=password>" : "<article>Offline sample</article>")
                """
            let engine = WebKitPage(restoration: PageRestoration(address: address), simulated: html)
            defer { engine.close() }
            engine.offlinePictureFixture = true
            engine.status.allowsTabPicture = true
            var ready = false
            let view = try #require(engine.open { ready = $0 } as? WKWebView)
            let frame = CGRect(x: 0, y: 0, width: 500, height: 320)
            view.frame = frame
            let host = NSView(frame: frame)
            host.addSubview(view)
            let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
            window.contentView = host
            let deadline = ContinuousClock.now + .seconds(8)
            while !ready, .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
            try #require(ready)
            try #require(engine.status.secureSite == "picture.example")
            // The selected view is about to be detached, as when switching tabs.
            let live = await engine.status.tabPicture?(true)
            view.removeFromSuperview()
            let detached = await engine.status.tabPicture?(true)
            if sensitive || ProcessInfo.processInfo.operatingSystemVersion.majorVersion < 27 {
                #expect(live == nil && detached == nil)
            } else {
                for image in [live, detached] {
                    let picture = try #require(image)
                    #expect(picture.size.width <= 360)
                    let data = try #require(picture.tiffRepresentation)
                    let bitmap = try #require(NSBitmapImageRep(data: data))
                    let color = try #require(
                        bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.sRGB))
                    #expect(color.redComponent > 0.75 && color.greenComponent < 0.4 && color.blueComponent > 0.75)
                }
            }
            engine.offlinePictureFixture = false
            #expect(await engine.status.tabPicture?(true) == nil)
        }
    #endif

    @Test(arguments: ["login", "SIGN-IN", "oauth", "password", "checkout", "payment", "%73ignin"])
    func `Common credential and payment paths are excluded`(path: String) throws {
        let url = try #require(URL(string: "https://birds.example/" + path))
        #expect(WebKitPage.signInAddress(url))
    }

    #if os(macOS)
        @Test func `A file request requires the original secure main document and stops before redirects`() async throws
        {
            let address = try #require(AddressInput.destination("birds.example/"))
            let engine = WebKitPage(restoration: PageRestoration(address: address), simulated: "<body>Test</body>")
            defer { engine.close() }
            let page = engine.status
            page.scripts = ScriptPolicy()
            var ready = false
            let view = try #require(engine.open { ready = $0 } as? WKWebView)
            let limit = ContinuousClock.now + .seconds(8)
            while !ready, .now < limit { try await Task.sleep(for: .milliseconds(10)) }
            try #require(ready)
            let (main, embedded) = try await DocumentFrames.capture(in: view)
            try #require(main.securityOrigin.host == embedded.securityOrigin.host)
            page.canAnswer = { true }
            #expect(engine.uploadSite(view, frame: main, directories: false) == nil)
            page.location = .web(address, secure: true)
            let site = try #require(engine.uploadSite(view, frame: main, directories: false))
            #expect(site == "birds.example")
            #expect(engine.uploadSite(view, frame: main, directories: true) == nil)
            #expect(engine.uploadSite(view, frame: embedded, directories: false) == nil)
            page.location = .web(try #require(AddressInput.destination("birds.example/other")), secure: true)
            #expect(engine.uploadSite(view, frame: main, directories: false) == nil)
            page.location = .web(address, secure: true)
            let selected = URL.temporaryDirectory.appending(path: "chosen")
            var released = [URL]()
            var stopped = false
            page.releaseFile = { released.append($0) }
            page.pickFiles = { [weak engine] _, _, _ in
                engine?.webView(view, didStartProvisionalNavigation: nil)
                stopped = Task.isCancelled
                return [selected]
            }
            let window = NSWindow()
            let result: [URL]? = await withCheckedContinuation { reply in
                page.selectFiles(in: window, site: site, multiple: false) { reply.resume(returning: $0) }
            }
            #expect(stopped)
            #expect(result == nil)
            #expect(released == [selected])
            #expect(engine.uploadSite(view, frame: main, directories: false) == nil)
        }
    #endif

    @Test(arguments: ["alert", "confirm", "prompt"])
    func `WebKit receives the answer and a repeated question is declined`(kind: String) async throws {
        let url = try #require(URL(string: "https://birds.example/"))
        let address = try #require(WebAddress(url))
        let engine = WebKitPage(restoration: PageRestoration(address: address), simulated: "<p>Question</p>")
        defer { engine.close() }
        var ready = false
        let view = try #require(engine.open { ready = $0 } as? WKWebView)
        let deadline = ContinuousClock.now + .seconds(6)
        while !ready && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(ready)
        #expect(!view.configuration.defaultWebpagePreferences.allowsContentJavaScript)
        // A simulated request has no TLS connection or key window.
        engine.status.location = .web(address, secure: true)
        engine.status.canAnswer = { true }
        let panels = engine.status.panels
        let script =
            switch kind {
            case "alert": "alert('Question'); 'done'"
            case "confirm": "String(confirm('Question'))"
            default: "prompt('Question','sample')"
            }
        let evaluation = Task { @MainActor in
            try await view.evaluateJavaScript(script, in: nil, contentWorld: .defaultClient) as? String
        }
        defer { evaluation.cancel() }
        let questionDeadline = ContinuousClock.now + .seconds(6)
        while panels.question == nil && .now < questionDeadline { try await Task.sleep(for: .milliseconds(10)) }
        let question = try #require(panels.question)
        #expect(question.site == "birds.example")
        #expect(question.message == "Question")
        let expected: PageQuestion.Kind = kind == "alert" ? .alert : kind == "confirm" ? .confirm : .prompt("sample")
        #expect(question.kind == expected)
        panels.finish(question, value: "answer")
        let result = try await evaluation.value
        #expect(result == (kind == "alert" ? "done" : kind == "confirm" ? "true" : "answer"))
        var repeated: Bool?
        let attempt = Task { @MainActor in
            repeated =
                try await view.evaluateJavaScript("confirm('Again')", in: nil, contentWorld: .defaultClient) as? Bool
        }
        defer {
            attempt.cancel()
            panels.cancel()
        }
        let end = ContinuousClock.now + .seconds(3)
        while repeated == nil && panels.question == nil && .now < end {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(panels.question == nil)
        #expect(repeated == false)
    }

    @Test func `A script in a child cannot manufacture a click or borrow the main frame`() async throws {
        let edits = PageEdits()
        let configuration = WKWebViewConfiguration()
        edits.install(in: configuration.userContentController)
        let view = WKWebView(frame: .zero, configuration: configuration)
        edits.attach(view)
        defer { edits.detach() }
        view.loadHTMLString("<body>Example</body>", baseURL: nil)
        let deadline = ContinuousClock.now + .seconds(6)
        while view.isLoading && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        let (main, child) = try await DocumentFrames.capture(in: view)
        _ = try await view.evaluateJavaScript("document.body.click()", in: child, contentWorld: .page)
        #expect(await !edits.takeClick(view, in: child))
        #expect(await !edits.takeClick(view, in: main))
        _ = try await view.evaluateJavaScript(
            "document.querySelector('iframe').remove()", in: main, contentWorld: .page)
        #expect(await !edits.takeClick(view, in: child))
    }

    @Test func `A new window link stays blocked until a native click`() async throws {
        let url = try #require(URL(string: "https://birds.example/"))
        let address = try #require(WebAddress(url))
        let html = """
            <a id="related" target="_blank" href="https://notes.example/field">Notes</a>
            """
        let engine = WebKitPage(restoration: PageRestoration(address: address), simulated: html)
        defer { engine.close() }
        var ready = false
        let view = try #require(engine.open { ready = $0 } as? WKWebView)
        let deadline = ContinuousClock.now + .seconds(6)
        while !ready && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(ready)
        let page = engine.status
        page.location = .web(address, secure: true)
        page.canAnswer = { true }
        var children = 0
        page.openClickedTab = { _ in
            children += 1; return true
        }
        _ = try await view.evaluateJavaScript(
            "document.getElementById('related').click()", in: nil, contentWorld: .defaultClient)
        let popupDeadline = ContinuousClock.now + .seconds(6)
        while page.panels.popup == nil && .now < popupDeadline { try await Task.sleep(for: .milliseconds(10)) }
        let offer = try #require(page.panels.popup)
        #expect(children == 0)
        #expect(offer.site == "birds.example")
        #expect(offer.destination.url.absoluteString == "https://notes.example/field")
        #expect(view.url == url)
        #expect(!view.canGoBack)
        #expect(page.panels.take(offer, on: page) == nil)
        page.panels.permit(offer.site)
        #expect(page.panels.take(offer, on: page) == offer.destination)
        #expect(view.url == url)
    }
}
