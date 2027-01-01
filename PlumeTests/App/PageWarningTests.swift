import Foundation
import Testing

@testable import Plume

/// Tests what Plume says about the page on screen, on every device.
@MainActor struct PageWarningTests {
    private let page = PageNavigation()

    private func visit(_ address: String, secure: Bool = true) throws {
        let url = try #require(URL(string: address))
        page.location = .web(try #require(WebAddress(url)), secure: secure)
    }

    private func refuse(_ device: DeviceRequest.Resource) async throws {
        if device == .location { return page.refusedLocation() }
        let permissions = SitePanelModel()
        page.canAnswer = { true }
        permissions.attach(page)
        let request = try #require(
            DeviceRequest(
                location: page.location, origin: "birds.example", frame: "birds.example", embedded: false,
                resource: device))
        #expect(await page.authorizeHardware(request) { _ in false } == false)
        permissions.detach(page)
    }

    @Test(
        arguments: [
            (DeviceRequest.Resource.microphone, "microphone", "mic.slash"), (.camera, "camera", "video.slash"),
            (.location, "location", "location.slash"),
        ])
    func `Each blocked device is named and leads to Settings`(
        device: DeviceRequest.Resource, word: String, symbol: String
    ) async throws {
        try visit("https://birds.example")
        #expect(PageWarning(page) == nil)
        try await refuse(device)
        let warning = try #require(PageWarning(page))
        #expect(warning.device == device)
        #expect(warning.symbol == symbol)
        #expect(warning.text.localizedCaseInsensitiveContains(word))
        #expect(warning.text.contains("Settings"))
        // The next document starts without the old news.
        page.replacedDocument()
        #expect(PageWarning(page) == nil)
    }

    @Test func `Two devices at once explain the one that stopped them`() async throws {
        try visit("https://birds.example")
        try await refuse(.both)
        let warning = try #require(PageWarning(page))
        #expect(warning.device == .microphone || warning.device == .camera)
    }

    @Test(arguments: [("http://192.168.0.1", "192.168.0.1:80"), ("http://192.168.0.1:8080", "192.168.0.1:8080")])
    func `An open connection is named only where the person allowed it`(address: String, site: String) async throws {
        try visit(address, secure: false)
        #expect(PageWarning(page) == nil)
        let exceptions = HTTPExceptions()
        page.httpExceptions = exceptions
        #expect(PageWarning(page) == nil)
        try #require(await exceptions.change(site, allow: true))
        let warning = try #require(PageWarning(page))
        #expect(warning.device == nil)
        #expect(warning.text.contains(site))
        try #require(await exceptions.change(site, allow: false))
        #expect(PageWarning(page) == nil)
    }

    @Test func `A page that isn’t a website has nothing to explain`() {
        page.refusedLocation()
        #expect(PageWarning(page) == nil)
        #expect(PageWarning(nil) == nil)
    }
}
