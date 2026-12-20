import Foundation
import Testing
import XPC

@testable import Plume

/// Native download controls use the active CEF attempt and acknowledge its state.
@MainActor struct ChromiumTransferTests {
    @Test func generatedFilesCannotOpenOrReplay() async throws {
        let url = try #require(URL(string: "https://coast.example/file.pdf"))
        let address = try #require(WebAddress(url))
        let transfer = ChromiumTransfer(source: address, page: "test", id: 19, generated: true) { _ in
            Issue.record("A generated transfer cannot send a replay command.")
        }
        transfer.update(paused: false, pausable: true)
        #expect(!transfer.allowsAutomaticOpen)
        #expect(!transfer.supportsPause)
        #expect(await transfer.pause() == nil)
        #expect(!transfer.supportsRestart)
        transfer.end(success: true, again: true)
        #expect(!transfer.canDownloadAgain)
    }

    /// Pause waits for CEF's paused state.
    ///
    /// Only the token from that pause resumes it.
    @Test func confirmedPauseAndResume() async throws {
        let url = try #require(URL(string: "https://coast.example/file.pdf"))
        let address = try #require(WebAddress(url))
        var transfer: ChromiumTransfer?
        var commands: [String] = []
        let attempt = ChromiumTransfer(source: address, page: "test", id: 17) { operation in
            commands.append(operation)
            switch operation {
            case "pauseDownload": transfer?.update(paused: true, pausable: true)
            case "resumeDownload": transfer?.update(paused: false, pausable: true)
            default: break
            }
        }
        transfer = attempt
        defer { transfer = nil }
        #expect(!attempt.supportsPause && !attempt.supportsRestart)
        attempt.update(paused: false, pausable: true)
        #expect(attempt.supportsPause)
        let token = try #require(await attempt.pause())
        #expect(!attempt.supportsPause)
        #expect(!(await attempt.restart(using: nil)))
        #expect(!(await attempt.restart(using: Data([1]))))
        #expect(commands == ["pauseDownload"])
        #expect(await attempt.restart(using: token))
        #expect(commands == ["pauseDownload", "resumeDownload"])
        #expect(attempt.supportsPause)
        #expect(!(await attempt.restart(using: token)))
    }

    /// A terminal or lost connection cannot produce a pause token or accept a late acknowledgement.
    @Test(arguments: [true, false])
    func interruptedPause(completed: Bool) async throws {
        let url = try #require(URL(string: "https://coast.example/file.pdf"))
        let address = try #require(WebAddress(url))
        var transfer: ChromiumTransfer?
        let attempt = ChromiumTransfer(source: address, page: "test", id: 19) { operation in
            guard operation == "pauseDownload" else { return }
            if completed {
                transfer?.end(success: true, again: true)
            } else {
                transfer?.transportLost()
            }
            transfer?.update(paused: true, pausable: true)
        }
        transfer = attempt
        defer { transfer = nil }
        attempt.update(paused: false, pausable: true)
        #expect(await attempt.pause() == nil)
        #expect(!attempt.supportsPause && !attempt.canDownloadAgain)
        #expect(await attempt.cancel() == completed)
    }

    /// Explicit Stop has a distinct command and waits for terminal confirmation.
    @Test func stop() async throws {
        let url = try #require(URL(string: "https://coast.example/file.pdf"))
        let address = try #require(WebAddress(url))
        var transfer: ChromiumTransfer?
        var commands: [String] = []
        let attempt = ChromiumTransfer(source: address, page: "test", id: 23) { operation in
            commands.append(operation)
            if operation == "stopDownload" {
                transfer?.end(success: false, again: true)
            }
        }
        transfer = attempt
        defer { transfer = nil }
        #expect(await attempt.cancel())
        #expect(commands == ["stopDownload"])
        #expect(await attempt.cancel())
        #expect(commands == ["stopDownload"])
    }

    /// A service reply cannot synthesize an authorization or restore an old download on a fresh page.
    @Test func unsolicitedDownloadAgain() throws {
        let address = try #require(AddressInput.destination("https://coast.example/notes.pdf"))
        let request = PageRestoration(address: address, engine: .chromium)
        let page = ChromiumPage(storage: WebKitStorage(), space: nil, restoration: request)
        let model = BrowserModel(engine: page, restoration: request)
        defer { model.close() }
        let downloads = DownloadsModel()
        page.status.downloads = downloads
        _ = model.open()
        var event = XPCDictionary()
        event["id"] = Int64(25)
        event["url"] = address.url.absoluteString
        event["name"] = "notes.pdf"
        event["mime"] = "application/pdf"
        event["generated"] = false
        event["confirm"] = false
        for value in [Int64(-1), 23, Int64.max] {
            event["retry"] = value
            page.receive("download", ChromiumEvent(ChromiumSnapshot(event)))
            #expect(downloads.items.isEmpty)
        }
    }
}
