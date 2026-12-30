import Foundation
import Testing

@testable import Plume

/// Checks who may use a pretend work account or certificate without asking.
@MainActor struct WorkSignInTests {
    private let suite = "Plume work " + UUID().uuidString
    private let robin = WorkProof.certificate(name: "Robin", digest: Data(repeating: 1, count: 32))

    @Test func `A choice belongs to one server one space and one certificate`() throws {
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let space = UUID()
        let saved = WorkSignIns(space: space, defaults: defaults)
        saved.allow(robin, on: "intranet.example")
        saved.allow(robin, on: "intranet.example")
        #expect(saved.choices.count == 1)
        let again = WorkSignIns(space: space, defaults: defaults)
        #expect(again.trusts(robin, on: "intranet.example"))
        for site in ["intranet.example:8443", "www.intranet.example", "example"] {
            #expect(!again.trusts(robin, on: site) && !again.knows(site))
        }
        // The name is only for people. Another certificate can have the same one.
        #expect(
            !again.trusts(.certificate(name: "Robin", digest: Data(repeating: 2, count: 32)), on: "intranet.example"))
        #expect(!again.trusts(.account, on: "intranet.example"))
        #expect(WorkSignIns(space: UUID(), defaults: defaults).choices.isEmpty)
        #expect(defaults.data(forKey: "protected.work." + space.uuidString)?.range(of: Data("intranet".utf8)) == nil)
    }

    @Test func `A removed choice doesn't return with an older copy of the list`() throws {
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let space = UUID(), key = "protected.work." + space.uuidString
        let saved = WorkSignIns(space: space, defaults: defaults)
        saved.allow(.account, on: "intranet.example")
        let older = try #require(defaults.data(forKey: key))
        saved.remove(try #require(saved.choices.first))
        #expect(saved.choices.isEmpty)
        defaults.set(older, forKey: key)
        #expect(WorkSignIns(space: space, defaults: defaults).choices.isEmpty)
        // A list moved from another space, or damaged, grants nothing either.
        saved.allow(.account, on: "intranet.example")
        let other = UUID()
        defaults.set(defaults.data(forKey: key), forKey: "protected.work." + other.uuidString)
        #expect(WorkSignIns(space: other, defaults: defaults).choices.isEmpty)
        saved.erase()
        #expect(defaults.data(forKey: key) == nil && WorkSignIns(space: space, defaults: defaults).choices.isEmpty)
    }

    @Test func `A renewed certificate with the same name is its own choice`() throws {
        let saved = WorkSignIns(space: UUID(), defaults: nil)
        let renewed = WorkProof.certificate(name: "Robin", digest: Data(repeating: 0xAB, count: 32))
        saved.allow(robin, on: "intranet.example")
        #expect(saved.mark(of: try #require(saved.choices.first)) == nil)
        saved.allow(renewed, on: "intranet.example")
        #expect(Set(saved.choices.map(\.id)).count == 2)
        #expect(Set(saved.choices.compactMap(saved.mark)) == ["01010101", "ABABABAB"])
        saved.remove(try #require(saved.choices.first { $0.proof == robin }))
        #expect(saved.trusts(renewed, on: "intranet.example") && !saved.trusts(robin, on: "intranet.example"))
    }

    @Test func `Forgetting a site leaves the other servers and their ports`() throws {
        let saved = WorkSignIns(space: UUID(), defaults: nil)
        for site in ["intranet.example", "intranet.example:8443", "wiki.example"] {
            saved.allow(.account, on: site)
            saved.allow(robin, on: site)
        }
        #expect(saved.forget("intranet.example") && saved.forget("unknown.example"))
        #expect(Set(saved.choices.map(\.site)) == ["intranet.example:8443", "wiki.example"])
    }

    @Test func `The list has a limit and says when it is full`() {
        let saved = WorkSignIns(space: UUID(), defaults: nil)
        for index in 0...WorkSignIns.limit { saved.allow(.account, on: "site\(index).example") }
        #expect(saved.choices.count == WorkSignIns.limit && saved.failed)
    }

    @Test(
        arguments: [
            (nil, 0, nil), ("", 0, nil), ("once:0", 0, "0 once"), ("always:0", 0, "0 always"), ("once:1", 0, nil),
            ("always:1", 2, "1 always"), ("once:2", 2, nil), ("once:-1", 2, nil), ("never:0", 2, nil),
            ("always", 1, nil), ("always:0:0", 1, nil),
        ] as [(String?, Int, String?)])
    func `Only a listed answer counts`(answer: String?, count: Int, expected: String?) {
        let choice = PageQuestion.work(answer, of: count)
        #expect(choice.map { "\($0.index) \($0.always ? "always" : "once")" } == expected)
    }

    @Test func `A private window has nowhere to keep a choice`() {
        #expect(WebKitStorage().work == nil)
        #expect(WebKitStorage(identifier: UUID())?.work != nil)
    }
}
