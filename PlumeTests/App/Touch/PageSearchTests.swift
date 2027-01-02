import Testing
import WebKit  // plume-allow: tests which touches may close the system’s search in a page

@testable import Plume

/// Tests who gets the keyboard while the system’s search is open in a page.
@MainActor @Suite(.serialized) struct PageSearchTests {
    /// What the system sends along when a finger comes down.
    private final class Touch: UIEvent {
        override var type: UIEvent.EventType { .touches }
    }

    /// Puts an empty page on screen, where the system can show its search.
    private func page() throws -> (DocumentSurface, UIWindow) {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene), controller = UIViewController()
        let configuration = WKWebViewConfiguration()  // plume-allow: an empty offline page
        configuration.websiteDataStore = .nonPersistent()
        let page = DocumentSurface(frame: scene.screen.bounds, configuration: configuration)
        page.moved = { _ in }
        page.loadHTMLString("<p>Field notes</p>", baseURL: nil)
        controller.view.addSubview(page)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        return (page, window)
    }

    private func touch(_ page: DocumentSurface) {
        _ = page.hitTest(CGPoint(x: 100, y: 100), with: Touch())
    }

    private func isSearching(_ page: DocumentSurface) -> Bool { page.findInteraction?.isFindNavigatorVisible == true }

    @Test func `Only a new touch takes the keyboard from a search that just opened`() throws {
        let (page, window) = try page()
        defer { window.isHidden = true }
        touch(page)
        page.find()
        try #require(isSearching(page))
        // WebKit answers the tap before late, and can ask more than once.
        #expect(!page.becomeFirstResponder() && !page.becomeFirstResponder())
        #expect(isSearching(page))
        _ = page.hitTest(CGPoint(x: 100, y: 100), with: nil)
        #expect(isSearching(page))
        touch(page)
        #expect(!isSearching(page))
        #expect(page.becomeFirstResponder())
        #expect(!isSearching(page))
    }

    /// VoiceOver and the Tab key reach a field in the page without a touch.
    @Test func `After a while the page can take the keyboard without a touch`() async throws {
        let (page, window) = try page()
        defer { window.isHidden = true }
        page.find()
        try await Task.sleep(for: .milliseconds(3100))
        // The app’s own window can close the search meanwhile. This way in doesn’t start the time again.
        page.findInteraction?.presentFindNavigator(showingReplace: false)
        try #require(isSearching(page))
        #expect(page.becomeFirstResponder())
    }

    @Test func `A closed search keeps nothing from the page`() throws {
        let (page, window) = try page()
        defer { window.isHidden = true }
        page.find()
        try #require(isSearching(page))
        page.findInteraction?.dismissFindNavigator()
        #expect(page.becomeFirstResponder())
    }
}
