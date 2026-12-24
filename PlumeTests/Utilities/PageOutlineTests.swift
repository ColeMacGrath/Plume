import AppKit
import Testing
@testable import Plume

/// Checks what assistive apps can read of a Chromium page when the page's own description can't be trusted.
struct PageOutlineTests {
    private func change(_ json: String) throws -> OutlineChange {
        try #require(OutlineChange.read(Data(json.utf8)))
    }

    private func place(_ id: Int, in tree: String = "main") -> PageOutline.Place { .init(tree: tree, id: id) }

    private func page() throws -> PageOutline {
        var outline = PageOutline()
        outline.apply(
            try change(
                """
                {"tree":"main","top":true,"root":1,"end":true,"nodes":[
                {"i":1,"r":"rootWebArea","b":[0,0,800,600],"c":[2,3]},
                {"i":2,"r":"genericContainer","b":[0,100,800,300],"p":[0,50],"c":[4]},
                {"i":3,"r":"iframe","b":[10,500,200,100],"f":"inner"},
                {"i":4,"r":"button","n":"Book","b":[20,80,100,40],"o":2}]}
                """))
        return outline
    }

    /// A part's place includes every scrolled container and frame around it.
    @Test func placesFollowScrolling() throws {
        var outline = try page()
        #expect(outline.box(of: place(4)) == CGRect(x: 20, y: 130, width: 100, height: 40))
        outline.scroll = CGPoint(x: 0, y: 30)
        #expect(outline.box(of: place(4)) == CGRect(x: 20, y: 100, width: 100, height: 40))
        outline.apply(
            try change(
                #"{"tree":"inner","top":false,"root":1,"end":true,"nodes":[{"i":1,"r":"rootWebArea","b":[0,0,200,100],"c":[2]},{"i":2,"r":"link","b":[5,6,7,8]}]}"#
            ))
        #expect(outline.box(of: place(2, in: "inner")) == CGRect(x: 15, y: 476, width: 7, height: 8))
        #expect(outline.parent(of: place(1, in: "inner")) == place(3))
        #expect(outline.children(of: place(3)) == [place(1, in: "inner")])
    }

    /// Chromium describes frames in any order, so one that comes before its page must still be there afterwards.
    @Test func framesCanComeFirst() throws {
        var outline = PageOutline()
        let inner =
            #"{"tree":"inner","top":false,"root":1,"end":true,"nodes":[{"i":1,"r":"rootWebArea","b":[0,0,200,100]}]}"#
        let page =
            #"{"tree":"TREE","top":true,"root":1,"end":true,"nodes":[{"i":1,"r":"iframe","b":[0,0,9,9],"f":"FRAME"}]}"#
        outline.apply(try change(inner))
        outline.apply(
            try change(page.replacing("TREE", with: "main").replacing("FRAME", with: "inner")))
        #expect(outline.children(of: place(1)) == [place(1, in: "inner")])
        // The next page's frame can also come first, and the old page's goes away with it.
        outline.apply(try change(inner.replacing("inner", with: "other")))
        outline.apply(
            try change(page.replacing("TREE", with: "next").replacing("FRAME", with: "other")))
        #expect(outline.children(of: place(1, in: "next")) == [place(1, in: "other")])
        #expect(outline[place(1, in: "inner")] == nil)
        // One that never found its page is dropped with the page after that.
        outline.apply(try change(inner.replacing("inner", with: "lost")))
        for name in ["third", "fourth"] {
            outline.apply(try change(page.replacing("TREE", with: name).replacing("FRAME", with: "none")))
        }
        #expect(outline[place(1, in: "lost")] == nil)
    }

    /// A page that describes a loop, or a part inside two others, still ends and shows each part once.
    @Test func loopsEnd() throws {
        var outline = try page()
        outline.apply(
            try change(
                #"{"tree":"main","end":true,"nodes":[{"i":2,"r":"group","b":[0,0,1,1],"o":4,"c":[4,1,2]},{"i":4,"r":"group","b":[0,0,1,1],"o":2,"c":[2,4]}]}"#
            ))
        var seen: [PageOutline.Place] = []
        outline.walk(from: try #require(outline.root)) { place, _ in
            seen.append(place)
            return true
        }
        #expect(Set(seen).count == seen.count)
        #expect(outline.box(of: place(4)) != nil)
    }

    /// A part named many times is read once, so a small page can’t become an endless one.
    @Test func repeatedPartsAreReadOnce() throws {
        var outline = PageOutline()
        // Each level names the next one twice. Reading both every time would double the work at every level.
        let nodes = (1..<40).map {
            #"{"i":\#($0),"r":"group","b":[0,0,1,1],"c":[\#($0 + 1),\#($0 + 1)]}"#
        }
        outline.apply(
            try change(#"{"tree":"main","top":true,"root":1,"end":true,"nodes":[\#(nodes.joined(separator: ","))]}"#))
        var count = 0
        outline.walk(from: try #require(outline.root)) { _, _ in
            count += 1
            return true
        }
        #expect(count == 39)
        #expect(outline.children(of: place(1)) == [place(2)])
    }

    /// Frames count toward the limit on documents, and so do their names.
    @Test func framesAreLimited() throws {
        var outline = PageOutline()
        let long = String(repeating: "x", count: 129)
        let frames = [long] + (0..<400).map { "frame\($0)" }
        let nodes = frames.enumerated().map { #"{"i":\#($0 + 2),"r":"iframe","b":[0,0,1,1],"f":"\#($1)"}"# }
        outline.apply(
            try change(#"{"tree":"main","top":true,"root":2,"end":false,"nodes":[\#(nodes.joined(separator: ","))]}"#))
        for frame in frames {
            outline.apply(
                try change(
                    #"{"tree":"\#(frame)","root":1,"end":false,"nodes":[{"i":1,"r":"group","b":[0,0,1,1]}]}"#))
        }
        let shown = frames.indices.filter { !outline.children(of: place($0 + 2)).isEmpty }
        #expect(shown.count == 255)
        #expect(!shown.contains(0))
    }

    /// Removed parts are forgotten, and a new page replaces the old one.
    @Test func removedPartsGoAway() throws {
        var outline = try page()
        outline.apply(
            try change(#"{"tree":"main","end":false,"nodes":[{"i":1,"r":"rootWebArea","b":[0,0,800,600],"c":[3]}]}"#))
        // The rest of the change could still place it somewhere else.
        #expect(outline[place(4)] != nil)
        outline.apply(try change(#"{"tree":"main","end":true}"#))
        #expect(outline[place(2)] == nil)
        #expect(outline[place(4)] == nil)
        #expect(outline[place(3)] != nil)
        outline.apply(
            try change(
                #"{"tree":"next","top":true,"root":1,"end":true,"nodes":[{"i":1,"r":"rootWebArea","b":[0,0,8,6]}]}"#))
        #expect(outline.root == place(1, in: "next"))
        #expect(outline[place(3)] == nil)
    }

    /// Impossible places and oversized or broken messages are refused.
    @Test(arguments: [
        "{", #"{"tree":"main"}"#, #"{"tree":"main","end":true,"nodes":[{"i":1,"r":"button","b":[0,0,1]}]}"#,
        #"{"tree":"main","end":true,"nodes":[{"i":1,"r":"button","b":[1e300,0,1,1]}]}"#,
    ])
    func brokenChangesAreRefused(json: String) {
        #expect(OutlineChange.read(Data(json.utf8)) == nil)
    }

    /// The limit holds however much a page describes.
    @Test func hugePagesStopGrowing() {
        #expect(OutlineChange.read(Data(count: OutlineChange.limit + 1)) == nil)
        var outline = PageOutline()
        let limit = PageOutline.limit
        for start in stride(from: 0, to: limit + 2000, by: 1000) {
            let nodes = (start..<start + 1000).map { #"{"i":\#($0),"r":"button","b":[0,0,1,1]}"# }
            let json = #"{"tree":"main","top":true,"end":false,"nodes":[\#(nodes.joined(separator: ","))]}"#
            if let change = OutlineChange.read(Data(json.utf8)) { outline.apply(change) }
        }
        #expect(outline[place(limit - 1)] != nil)
        #expect(outline[place(limit)] == nil)
    }

    /// Plain boxes give way to their contents, while names, controls and regions stay.
    @Test func layoutBoxesAreSkipped() {
        #expect(PageRole.skips(PageNode(id: 1, role: "genericContainer")))
        #expect(!PageRole.skips(PageNode(id: 1, role: "genericContainer", name: "Prices")))
        #expect(PageRole.skips(PageNode(id: 1, role: "staticText", name: " \n")))
        #expect(!PageRole.skips(PageNode(id: 1, role: "navigation")))
        #expect(PageRole.role(PageNode(id: 1, role: "something new")) == .group)
        #expect(PageRole.isLandmark(PageNode(id: 1, role: "main")))
        #expect(!PageRole.isLandmark(PageNode(id: 1, role: "region")))
    }
}
