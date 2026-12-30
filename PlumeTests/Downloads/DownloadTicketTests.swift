import Foundation
import Testing

@testable import Plume

/// Checks what the notice beside Downloads says, and when it opens and closes.
@MainActor struct DownloadTicketTests {
    private let ticket = DownloadTicket()
    private let model = DownloadsModel(
        files: DownloadFiles(root: .temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)))

    private func start() throws -> (transfer: FakeFileTransfer, item: DownloadItem) {
        let url = try #require(URL(string: "https://birds.example/file"))
        let transfer = FakeFileTransfer(source: try #require(WebAddress(url)))
        model.receive(transfer)
        return (transfer, try #require(model.items.first))
    }

    @Test func `It opens when the file lands and says when it fails`() async throws {
        let file = try start()
        ticket.begin([file.item])
        #expect(!ticket.isOpen)
        ticket.land()
        #expect(ticket.isOpen && ticket.state == .running && ticket.landings == 1)
        file.transfer.observer?.failed(resume: nil)
        ticket.end(file.item)
        #expect(ticket.isOpen && ticket.state == .failed)
        await model.end()
    }

    /// A small file can end before its picture reaches the button.
    @Test func `A file that ends in flight waits for its landing`() async throws {
        let file = try start()
        ticket.begin([file.item])
        file.transfer.observer?.failed(resume: nil)
        ticket.end(file.item)
        #expect(!ticket.isOpen)
        ticket.land()
        #expect(ticket.isOpen && ticket.state == .failed)
        await model.end()
    }

    @Test func `Files that begin together share one notice until all have ended`() async throws {
        let first = try start(), second = try start()
        ticket.begin([first.item])
        ticket.land()
        ticket.begin([second.item])
        ticket.land()
        #expect(ticket.items.count == 2 && ticket.state == .running)
        first.transfer.observer?.failed(resume: nil)
        ticket.end(first.item)
        #expect(ticket.state == .running)
        await second.item.cancel()
        #expect(ticket.state == .failed)
        await model.end()
    }

    @Test func `A cancelled file leaves nothing to say`() async throws {
        let file = try start()
        ticket.begin([file.item])
        await file.item.cancel()
        ticket.land()
        #expect(!ticket.isOpen && ticket.state == nil)
        await model.end()
    }

    @Test func `The open list of downloads replaces the notice`() async throws {
        let file = try start()
        ticket.begin([file.item])
        ticket.isMuted = true
        ticket.land()
        #expect(!ticket.isOpen)
        ticket.isMuted = false
        ticket.begin([file.item])
        ticket.land()
        #expect(ticket.isOpen)
        await model.end()
    }

    /// Closing during a flight, for another space, must not keep the next end from showing.
    @Test func `A notice closed in flight still tells about the next file`() async throws {
        let first = try start()
        ticket.begin([first.item])
        ticket.close()
        let second = try start()
        second.transfer.observer?.failed(resume: nil)
        ticket.end(second.item)
        #expect(ticket.isOpen && ticket.items.count == 1 && ticket.items.first === second.item)
        await model.end()
    }

    @Test func `It stays while the pointer is on it and leaves by itself`() async throws {
        let file = try start()
        ticket.begin([file.item])
        ticket.land()
        ticket.isHeld = true
        try await Task.sleep(for: Theme.ticketStart + .milliseconds(400))
        #expect(ticket.isOpen)
        ticket.isHeld = false
        let limit = ContinuousClock.now + Theme.ticketStart + .seconds(4)
        while ticket.isOpen, .now < limit { try await Task.sleep(for: .milliseconds(50)) }
        #expect(!ticket.isOpen)
        #expect(file.item.phase == .running)
        await model.end()
    }

    @Test func `Progress is unknown while one server hides a size`() async throws {
        let first = try start(), second = try start()
        ticket.begin([first.item, second.item])
        #expect(ticket.progress == nil)
        first.transfer.observer?.failed(resume: nil)
        second.transfer.observer?.failed(resume: nil)
        #expect(ticket.progress == 1)
        #expect(ticket.retryable != nil)
        await model.end()
    }
}
