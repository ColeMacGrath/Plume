import CoreGraphics
import Foundation

/// One part of a page as assistive apps see it, such as a link, a heading or a run of text.
nonisolated struct PageNode: Decodable, Sendable, Equatable {
    /// Its number within its document.
    var id = 0
    /// Chromium's name for what it is, such as `link` or `heading`.
    var role = ""
    /// The text that names it.
    var name = ""
    /// The text or state it holds, such as a field's contents.
    var value = ""
    /// Extra help the page wrote for it.
    var detail = ""
    /// Its place inside the container it scrolls or moves with, in the frame's own pixels.
    var box = CGRect.zero
    /// The number of that container.
    var container: Int?
    /// How far its own contents are scrolled.
    var scroll = CGPoint.zero
    /// The numbers of its parts, in reading order.
    var children: [Int] = []
    /// The document inside it, for an embedded frame.
    var frame: String?
    /// Chromium's flags, such as `focusable`, `ignored` or `checked`.
    var states: Set<String> = []
    /// A heading's or tree item's level.
    var level: Int?
    /// The selected part of a field's text.
    var selection: Range<Int>?

    private enum Key: String, CodingKey { case i, r, n, v, d, b, o, p, c, f, s, l, t }

    /// Reads one node the engine sent, refusing impossible places.
    ///
    /// - Parameter decoder: The decoder for one entry.
    /// - Throws: A decoding error when a required value is missing or out of range.
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        id = try values.decode(Int.self, forKey: .i)
        role = try values.decode(String.self, forKey: .r)
        name = try values.decodeIfPresent(String.self, forKey: .n) ?? ""
        value = try values.decodeIfPresent(String.self, forKey: .v) ?? ""
        detail = try values.decodeIfPresent(String.self, forKey: .d) ?? ""
        box = try Self.rectangle(values.decode([Double].self, forKey: .b))
        container = try values.decodeIfPresent(Int.self, forKey: .o)
        if let place = try values.decodeIfPresent([Double].self, forKey: .p) {
            scroll = try Self.rectangle(place + [0, 0]).origin
        }
        children = try values.decodeIfPresent([Int].self, forKey: .c) ?? []
        frame = try values.decodeIfPresent(String.self, forKey: .f)
        states = Set(try values.decodeIfPresent([String].self, forKey: .s) ?? [])
        level = try values.decodeIfPresent(Int.self, forKey: .l)
        if let ends = try values.decodeIfPresent([Int].self, forKey: .t), ends.count == 2, ends[0] >= 0, ends[1] >= 0 {
            selection = min(ends[0], ends[1])..<max(ends[0], ends[1])
        }
    }

    /// Creates a node for a test or preview.
    ///
    /// - Parameters:
    ///   - id: Its number.
    ///   - role: Chromium's name for what it is.
    ///   - name: The text that names it.
    ///   - children: The numbers of its parts.
    init(id: Int, role: String, name: String = "", children: [Int] = []) {
        self.id = id
        self.role = role
        self.name = name
        self.children = children
    }

    /// Checks four numbers from the engine.
    ///
    /// - Parameter numbers: The left, top, width and height.
    /// - Returns: The rectangle.
    /// - Throws: A decoding error for any other count, a number that isn't finite or an absurd distance.
    static func rectangle(_ numbers: [Double]) throws -> CGRect {
        guard numbers.count == 4, numbers.allSatisfy({ $0.isFinite && abs($0) < 1e8 }) else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Unusable place"))
        }
        return CGRect(x: numbers[0], y: numbers[1], width: max(0, numbers[2]), height: max(0, numbers[3]))
    }
}

/// A change to a page's outline, sent by the engine in parts of a bounded size.
nonisolated struct OutlineChange: Decodable, Sendable {
    /// One part that moved without other changes.
    struct Move: Decodable, Sendable {
        /// The part's number.
        let i: Int
        /// Its new place: left, top, width and height.
        let b: [Double]
        /// The number of the container it moves with.
        let o: Int?
    }

    /// Something that happened in the page, such as an alert.
    struct Event: Decodable, Sendable {
        /// Chromium's name for the event.
        let e: String
        /// The part it happened to.
        let i: Int
    }

    /// The document the change belongs to.
    let tree: String
    /// Whether this is the main document rather than an embedded one.
    let top: Bool?
    /// The document's topmost part.
    let root: Int?
    /// A part whose contents are replaced.
    let clear: Int?
    /// New and changed parts.
    let nodes: [PageNode]?
    /// Parts that only moved.
    let moves: [Move]?
    /// What happened.
    let events: [Event]?
    /// The document and the part that has the keyboard, where the change says so.
    let focusTree: String?
    /// The part that has the keyboard.
    let focus: Int?
    /// Whether this is the change's last part.
    let end: Bool

    /// The most bytes one part may take, matching the engine.
    static let limit = 4 << 20

    /// Reads one part of a change.
    ///
    /// - Parameter data: JSON from the engine.
    /// - Returns: The change, or nil for anything too large or malformed.
    static func read(_ data: Data) -> OutlineChange? {
        guard data.count <= limit else { return nil }
        return try? JSONDecoder().decode(OutlineChange.self, from: data)
    }

    /// Reads a large part of a change without blocking the interface.
    ///
    /// - Parameter data: JSON from the engine.
    /// - Returns: The change, or nil for anything too large or malformed.
    @concurrent static func decode(_ data: Data) async -> OutlineChange? { read(data) }
}

/// Everything assistive apps can know about a page: its documents, their parts and which has the keyboard.
///
/// The page decides what is in here, so nothing trusts it. Each part has one parent, which rules out loops, and the
/// total is limited.
nonisolated struct PageOutline: Sendable {
    /// Finds one part among all documents of the page.
    struct Place: Hashable, Sendable {
        /// The document.
        let tree: String
        /// The part's number.
        let id: Int
    }

    private struct Tree: Sendable {
        var nodes: [Int: PageNode] = [:]
        var parents: [Int: Int] = [:]
        var root: Int?
        /// The embedded frame that shows this document.
        var host: Place?
        /// Parts that lost their parent in the change being received.
        var loose: Set<Int> = []
        /// Whether a page has opened since this document came without one.
        var waited = false
    }

    /// The most parts kept for one page.
    ///
    /// A longer page stays readable up to this point.
    static let limit = 60_000
    /// The most documents kept for one page.
    private static let documents = 256
    /// The longest name of a document.
    private static let name = 128

    private var trees: [String: Tree] = [:]
    private var count = 0
    /// Documents that lost their frame in the change being received.
    private var detached: Set<String> = []
    /// The main document's scroll position, which the engine reports on its own.
    var scroll: CGPoint?
    /// The main document.
    private(set) var main: String?
    /// The part with the keyboard.
    private(set) var focus: Place?

    /// Creates an empty outline.
    init() {}

    /// The main document itself.
    var root: Place? { main.flatMap { tree in trees[tree]?.root.map { Place(tree: tree, id: $0) } } }

    /// Looks up a part.
    ///
    /// - Parameter place: Where it is.
    /// - Returns: The part, or nil once the page removed it.
    subscript(place: Place) -> PageNode? { trees[place.tree]?.nodes[place.id] }

    /// Applies one part of a change.
    ///
    /// - Parameter change: What the engine sent.
    mutating func apply(_ change: OutlineChange) {
        guard !change.tree.isEmpty, change.tree.utf8.count <= Self.name else { return }
        if change.top == true, change.tree != main, trees[change.tree]?.host == nil { open(change.tree) }
        guard trees[change.tree] != nil || trees.count < Self.documents else { return }
        // Taking it out avoids copying a whole document for every small change.
        var tree = trees.removeValue(forKey: change.tree) ?? Tree()
        if let clear = change.clear, let node = tree.nodes[clear] {
            for child in node.children where tree.parents[child] == clear { remove(child, from: &tree) }
            tree.nodes[clear]?.children = []
        }
        for node in change.nodes ?? [] { insert(node, into: &tree, named: change.tree) }
        for move in change.moves ?? [] {
            guard tree.nodes[move.i] != nil, let box = try? PageNode.rectangle(move.b) else { continue }
            tree.nodes[move.i]?.box = box
            tree.nodes[move.i]?.container = move.o
        }
        if let root = change.root, tree.nodes[root] != nil {
            if let old = tree.root, old != root { remove(old, from: &tree) }
            tree.root = root
            tree.parents[root] = nil
        }
        if change.end {
            for id in tree.loose where tree.parents[id] == nil && tree.root != id { remove(id, from: &tree) }
            tree.loose = []
        }
        trees[change.tree] = tree
        if change.end {
            for frame in detached where trees[frame]?.host == nil { drop(frame) }
            detached = []
        }
        if let id = change.focus { focus = Place(tree: change.focusTree ?? change.tree, id: id) }
    }

    private mutating func insert(_ node: PageNode, into tree: inout Tree, named name: String) {
        let old = tree.nodes[node.id]
        guard old != nil || count < Self.limit else { return }
        if old == nil { count += 1 }
        for child in old?.children ?? [] where tree.parents[child] == node.id {
            tree.parents[child] = nil
            tree.loose.insert(child)
        }
        var node = node
        // A part listed twice would be read twice, with everything inside it, at every level.
        var seen: Set<Int> = []
        node.children = node.children.prefix(Self.limit).filter { seen.insert($0).inserted }
        // The newest parent wins, so a part never has two. A long page can name more parts than Plume keeps.
        for child in node.children
        where child != node.id && child != tree.root
            && (tree.parents[child] != nil || tree.parents.count < Self.limit * 2)
        {
            tree.parents[child] = node.id
        }
        tree.nodes[node.id] = node
        // This document is out of the list while it changes, so it counts too.
        if let frame = node.frame, frame != name, frame != main, !frame.isEmpty, frame.utf8.count <= Self.name,
            trees[frame] != nil || trees.count + 1 < Self.documents
        {
            trees[frame, default: Tree()].host = Place(tree: name, id: node.id)
        }
    }

    /// Starts a new page, which replaces everything the previous one said.
    ///
    /// Chromium describes frames in any order, so a document that came early waits for the page it belongs to. One
    /// that is still waiting at the page after that is dropped.
    private mutating func open(_ page: String) {
        let old = main
        main = page
        focus = nil
        scroll = nil
        detached = []
        for (name, tree) in trees where tree.host == nil && name != page {
            if name == old || tree.waited { drop(name) } else { trees[name]?.waited = true }
        }
    }

    /// Forgets a document and every document inside it.
    private mutating func drop(_ name: String) {
        var pending = [name]
        while let next = pending.popLast() {
            guard let tree = trees.removeValue(forKey: next) else { continue }
            count -= tree.nodes.count
            pending += trees.filter { $0.value.host?.tree == next }.keys
        }
    }

    private mutating func remove(_ id: Int, from tree: inout Tree) {
        var pending = [id]
        while let next = pending.popLast() {
            tree.parents[next] = nil
            guard let node = tree.nodes.removeValue(forKey: next) else { continue }
            count -= 1
            if tree.root == next { tree.root = nil }
            pending += node.children.filter { tree.parents[$0] == next }
            // The same change can put the frame back, so its document goes only at the end.
            if let frame = node.frame, trees[frame]?.host?.id == next {
                trees[frame]?.host = nil
                detached.insert(frame)
            }
        }
    }

    // MARK: Reading

    /// The part that contains another, across frames.
    ///
    /// - Parameter place: The inner part.
    /// - Returns: Its parent, or nil at the top.
    func parent(of place: Place) -> Place? {
        guard let tree = trees[place.tree] else { return nil }
        if let parent = tree.parents[place.id] { return Place(tree: place.tree, id: parent) }
        return tree.root == place.id ? tree.host : nil
    }

    /// The parts directly inside another, in reading order.
    ///
    /// - Parameter place: The outer part.
    /// - Returns: Only parts that really belong to it.
    func children(of place: Place) -> [Place] {
        guard let tree = trees[place.tree], let node = tree.nodes[place.id] else { return [] }
        if let frame = node.frame, let inner = trees[frame], inner.host == place, let root = inner.root {
            return [Place(tree: frame, id: root)]
        }
        return node.children.filter { tree.parents[$0] == place.id && tree.nodes[$0] != nil }
            .map { Place(tree: place.tree, id: $0) }
    }

    /// Places a part in the visible page.
    ///
    /// - Parameter place: The part.
    /// - Returns: Its rectangle in the frame's pixels, before Plume's own zoom, or nil for a part that is gone.
    func box(of place: Place) -> CGRect? {
        guard let node = self[place] else { return nil }
        var box = node.box
        var current = place
        var container = node.container
        for _ in 0..<64 {
            var next: Place?
            if let container, container != current.id, self[Place(tree: current.tree, id: container)] != nil {
                next = Place(tree: current.tree, id: container)
            } else if let root = trees[current.tree]?.root, root != current.id {
                next = Place(tree: current.tree, id: root)
            } else {
                next = trees[current.tree]?.host
            }
            guard let next, let outer = self[next] else { break }
            let moved = next == root ? scroll ?? outer.scroll : outer.scroll
            box = box.offsetBy(dx: outer.box.minX - moved.x, dy: outer.box.minY - moved.y)
            current = next
            container = outer.container
        }
        return box
    }

    /// Walks a part and everything inside it, in reading order.
    ///
    /// - Parameters:
    ///   - start: Where to begin.
    ///   - visit: Called for each part. Return false to skip what is inside it.
    func walk(from start: Place, _ visit: (Place, PageNode) -> Bool) {
        var pending = [start]
        var left = Self.limit
        while let place = pending.popLast(), left > 0 {
            left -= 1
            guard let node = self[place], visit(place, node) else { continue }
            pending += children(of: place).reversed()
        }
    }
}
