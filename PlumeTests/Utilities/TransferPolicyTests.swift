import Foundation
import Testing
import WebKit
@testable import Plume

/// Tests the decisions used by the action, download and redirect delegates.
@MainActor struct TransferPolicyTests {
    @Test(arguments: ["https://birds.example", "http://birds.example", "file:///tmp/local", "data:text/plain,hi"])
    func `Only clicked main frame HTTPS GET requests qualify`(value: String) throws {
        let url = try #require(URL(string: value))
        var request = URLRequest(url: url)
        let expected = url.scheme == "https" ? url : nil
        #expect(TransferPolicy.address(request)?.url == expected)
        #expect(TransferPolicy.link(request, type: .linkActivated, main: true) == expected)
        #expect(TransferPolicy.link(request, type: .other, main: true) == nil)
        #expect(TransferPolicy.link(request, type: .linkActivated, main: false) == nil)
        #expect(TransferPolicy.accepted(request, initiated: true, main: true)?.url == expected)
        #expect(TransferPolicy.accepted(request, initiated: false, main: true) == nil)
        #expect(TransferPolicy.accepted(request, initiated: true, main: false) == nil)
        request.httpMethod = "POST"
        #expect(TransferPolicy.address(request) == nil)
        #expect(TransferPolicy.link(request, type: .linkActivated, main: true) == nil)
        #expect(TransferPolicy.accepted(request, initiated: true, main: true) == nil)
    }

    @Test func `Only a matching main frame link turns a displayable PDF into a download`() throws {
        let url = try #require(URL(string: "https://birds.example/file"))
        let other = try #require(URL(string: "https://birds.example/different"))
        let request = URLRequest(url: url)
        let pdf = URLResponse(url: url, mimeType: "application/pdf", expectedContentLength: 200, textEncodingName: nil)
        #expect(TransferPolicy.route(pdf, main: true, displayable: true, click: url) == .download)
        #expect(TransferPolicy.route(pdf, main: true, displayable: true, click: nil) == .allow)
        #expect(TransferPolicy.route(pdf, main: false, displayable: true, click: url) == .allow)
        #expect(TransferPolicy.route(pdf, main: false, displayable: false, click: url) == .cancel)
        #expect(TransferPolicy.matches(request, click: url))
        #expect(!TransferPolicy.matches(request, click: other))
        #expect(!TransferPolicy.matches(request, click: nil))
        #expect(!TransferPolicy.matches(nil, click: nil))
    }
}
