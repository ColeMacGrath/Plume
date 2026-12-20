import Foundation
import Testing

@testable import Plume

/// Verifies sealed requests and ordinary window isolation using disposable services.
@MainActor struct AssistantProposalTests {
    @Test func bookmarkReviewMatchesSavedAddress() throws {
        let destination = "https://birds.example/field-notes?part=2#flight"
        let proposal = AssistantProposal(
            generation: UUID(), name: "add_link",
            fields: ["space": "Aviary", "url": "https://birds.example/field-notes?utm_source=feed&part=2#flight"])
        let action = try #require(proposal.action)
        #expect(action.detail == destination)
        #expect(action.detail == action.address?.url.absoluteString)
    }

    @Test func authenticatedRequest() throws {
        let key = try FakeStorageKeys().create()
        let generation = UUID()
        var item = AssistantProposal(generation: generation, name: "create_space", fields: ["space": "Aviary"])
        let bytes = try item.seal(key)
        #expect(try AssistantProposal.open(bytes, cipher: key, generation: generation).id == item.id)
        #expect(throws: (any Error).self) { try AssistantProposal.open(bytes, cipher: key, generation: UUID()) }
        #expect(throws: (any Error).self) {
            try AssistantProposal.open(bytes.dropLast(), cipher: key, generation: generation)
        }
        item.deadline = .distantPast
        #expect(throws: (any Error).self) {
            try AssistantProposal.open(item.seal(key), cipher: key, generation: generation)
        }
        #expect(AssistantProposal(generation: generation, name: "read_page", fields: [:]).action == nil)
    }

    @Test func ordinaryServices() async throws {
        let root = WindowSessions(testing: ScriptPolicy())
        let directory = root.directory
        await directory.load()
        await root.linkRules.load()
        await root.proxy.load()
        let library = LibraryAccess.disposable()
        var chosen: UUID?
        func apply(_ tool: BrowserTool, _ fields: [String: String]) async -> Bool {
            await AssistantProposal(generation: UUID(), name: tool.rawValue, fields: fields)
                .apply(root: root, selected: directory.initial, library: library) { id in
                    chosen = id; return true
                }
        }
        let initial = try #require(directory.listings.first)
        #expect(await apply(.create, ["space": "Aviary"]))
        #expect(await !apply(.create, ["space": "Aviary"]))
        let created = try #require(directory.listings.last)
        #expect(await apply(.edit, ["space": "Aviary", "newName": "Garden"]))
        #expect(await !apply(.select, ["space": "Aviary"]))
        #expect(await apply(.select, ["space": "Garden"]))
        #expect(chosen == created.id)
        #expect(await !apply(.bookmark, ["space": "Garden", "url": "https://birds.example/"]))
        #expect(await apply(.bookmark, ["space": initial.name, "url": "https://birds.example/"]))
        let entries = try await library.store.search("", in: .bookmarks, space: library.space, limit: 2)
        #expect(entries.count == 1)
        #expect(await !apply(.route, ["domain": "*.example", "space": "Garden"]))
        #expect(await apply(.route, ["domain": "birds.example", "space": "Garden"]))
        #expect(await !apply(.route, ["domain": "birds.example", "space": initial.name]))
        #expect(root.linkRules.rows.first?.target == .space(created.id))
        #expect(await apply(.proxy, ["name": "Test", "endpoint": "https://proxy.example:443"]))
        #expect(root.proxy.configuration.endpoints.last?.credentialID == nil)
        #expect(root.proxy.configuration.endpoints.count == 1)
    }
}
