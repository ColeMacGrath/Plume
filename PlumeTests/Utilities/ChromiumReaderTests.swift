import AppKit
import Testing

@testable import Plume

/// Sends page descriptions to the reader as the engine does, without the engine.
struct ChromiumReaderTests {
    private final class Requests {
        var values: [Bool] = []
    }

    private func reader(_ requests: Requests) -> (PageReader, ChromiumView) {
        let view = ChromiumView()
        return (PageReader(view: view) { requests.values.append($0) }, view)
    }

    private func message(_ ids: Range<Int>, root: Bool = false, end: Bool, name: String = "") -> Data {
        var nodes = ids.map { #"{"i":\#($0),"r":"button","n":"\#(name)","b":[0,0,1,1]}"# }
        if root {
            let children = (2..<20_001).map(String.init).joined(separator: ",")
            nodes.insert(#"{"i":1,"r":"rootWebArea","b":[0,0,1,1],"c":[\#(children)]}"#, at: 0)
        }
        let rest = root ? #","root":1"# : ""
        return Data(
            #"{"tree":"main","top":true,"end":\#(end)\#(rest),"nodes":[\#(nodes.joined(separator: ","))]}"#.utf8)
    }

    private func wait(_ done: () -> Bool) async throws {
        for _ in 0..<500 where !done() { try await Task.sleep(for: .milliseconds(10)) }
        try #require(done())
    }

    @Test func `Large and small parts keep their order`() async throws {
        let requests = Requests()
        let (reader, view) = reader(requests)
        reader.start()
        let large = message(2..<5000, root: true, end: true, name: "old")
        let small = message(3..<4, end: true, name: "new")
        try #require(large.count > 16_384 && small.count < 16_384)
        reader.receive(large)
        // This one is small enough to be read at once, but it came second.
        reader.receive(small)
        #expect(reader.outline.root == nil)
        try await wait { reader.outline[.init(tree: "main", id: 3)]?.name == "new" }
        #expect(reader.outline[.init(tree: "main", id: 4)]?.name == "old")
        withExtendedLifetime(view) {}
    }

    @Test func `Nothing of a replaced page arrives late`() async throws {
        let requests = Requests()
        let (reader, view) = reader(requests)
        reader.start()
        reader.receive(message(2..<9000, root: true, end: true))
        reader.renew()
        #expect(requests.values == [true, true])
        try await Task.sleep(for: .milliseconds(400))
        #expect(reader.outline.root == nil)
        reader.stop()
        reader.renew()
        #expect(requests.values == [true, true, false])
        withExtendedLifetime(view) {}
    }

    @Test func `Too much at once starts the description again`() {
        let requests = Requests()
        let (reader, view) = reader(requests)
        reader.start()
        let part = Data(count: OutlineChange.limit)
        for _ in 0..<9 { reader.receive(part) }
        #expect(requests.values == [true, false, true])
        withExtendedLifetime(view) {}
    }
}
