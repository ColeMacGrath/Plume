import Foundation
import Testing
import WebKit

/// Captures real WebKit frames from a simulated document without network access.
@MainActor final class DocumentFrames: NSObject, WKScriptMessageHandler {
    private var main: WKFrameInfo?
    private var embedded: WKFrameInfo?

    func userContentController(
        _ userContentController: WKUserContentController, didReceive message: WKScriptMessage
    ) {
        if message.frameInfo.isMainFrame { main = message.frameInfo } else { embedded = message.frameInfo }
    }

    /// Collects the main frame and a same-site child using a temporary handler.
    ///
    /// - Parameter view: The loaded offline page.
    /// - Returns: The two frame descriptions in main and child order.
    /// - Throws: If either frame cannot be captured before the deadline.
    static func capture(in view: WKWebView) async throws -> (WKFrameInfo, WKFrameInfo) {
        let frames = DocumentFrames()
        let controller = view.configuration.userContentController
        controller.add(frames, name: "fixture")
        defer { controller.removeScriptMessageHandler(forName: "fixture") }
        _ = try await view.callAsyncJavaScript(
            """
            window.webkit.messageHandlers.fixture.postMessage(1);
            const child = document.createElement('iframe');
            document.body.append(child);
            const script = child.contentDocument.createElement('script');
            script.textContent = 'window.webkit.messageHandlers.fixture.postMessage(2)';
            child.contentDocument.body.append(script);
            """, contentWorld: .page)
        let until = ContinuousClock.now + .seconds(5)
        while (frames.main == nil || frames.embedded == nil), .now < until {
            try await Task.sleep(for: .milliseconds(10))
        }
        let main = try #require(frames.main)
        let embedded = try #require(frames.embedded)
        return (main, embedded)
    }
}
