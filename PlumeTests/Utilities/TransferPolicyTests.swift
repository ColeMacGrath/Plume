import Foundation
import Testing
import WebKit
@testable import Plume

/// Tests the decisions used by the action, download and redirect delegates.
@MainActor struct TransferPolicyTests {
    @Test func contextMenuUsesOnlyExactSecureTargets() throws {
        let target = try #require(TransferPolicy.menuTarget("https://cdn.example/photo.png?width=42#part"))
        #expect(target.url.absoluteString == "https://cdn.example/photo.png?width=42")
        #expect(TransferPolicy.address(URLRequest(url: target.url)) == target)
        for bad in [
            "", "file:///private/file", "javascript:void(0)", "data:text/plain,test",
            "https://name:secret@example.com/image", "http://site.example/image",
            "blob:https://site.example/abc", "https://site.example/" + String(repeating: "x", count: 8192),
        ] {
            #expect(TransferPolicy.menuTarget(bad) == nil)
        }
    }

    @Test func generatedFilesStayBoundToTheSource() throws {
        let url = try #require(URL(string: "https://birds.example/export"))
        let source = try #require(WebAddress(url))
        var form = URLRequest(url: url)
        form.httpMethod = "POST"
        form.httpBody = Data([1])
        let request = try #require(TransferPolicy.generated(form, from: source))
        #expect(request.matches(form))
        #expect(!request.matches(URLRequest(url: url)))
        let final = try #require(URL(string: "https://birds.example/result"))
        #expect(request.following(final).matches(URLRequest(url: final)))
        for invalid in ["http://birds.example/export", "https://birds.example:444/export", "https://other.example/"] {
            let target = try #require(URL(string: invalid))
            form.url = target
            #expect(TransferPolicy.generated(form, from: source) == nil)
            #expect(request.following(target).redirected == nil)
            let blob = try #require(URL(string: "blob:" + invalid))
            #expect(TransferPolicy.generated(URLRequest(url: blob), from: source) == nil)
        }
        let blob = try #require(URL(string: "blob:https://birds.example/file"))
        var file = URLRequest(url: blob)
        let accepted = try #require(TransferPolicy.generated(file, from: source))
        #expect(accepted.matches(file))
        file.httpBody = Data([2])
        #expect(!accepted.matches(file))
        #expect(TransferPolicy.generated(file, from: source) == nil)
    }

    @Test func aFormResponseNeedsAFile() throws {
        let url = try #require(URL(string: "https://birds.example/result"))
        func response(_ code: Int, _ disposition: String) throws -> HTTPURLResponse {
            try #require(
                HTTPURLResponse(
                    url: url, statusCode: code, httpVersion: nil, headerFields: ["Content-Disposition": disposition]))
        }
        let document = try response(200, "inline")
        #expect(!TransferPolicy.generatedAttachment(document, displayable: true))
        #expect(TransferPolicy.generatedAttachment(document, displayable: false))
        let attachment = try response(200, "Attachment; filename=sample.zip")
        #expect(TransferPolicy.generatedAttachment(attachment, displayable: true))
        let malformed = try response(200, "attachment-invalid")
        #expect(!TransferPolicy.generatedAttachment(malformed, displayable: true))
        #expect(TransferPolicy.route(malformed, main: true, displayable: true, click: url) == .allow)
        let failure = try response(403, "attachment")
        #expect(!TransferPolicy.generatedAttachment(failure, displayable: false))
    }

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
