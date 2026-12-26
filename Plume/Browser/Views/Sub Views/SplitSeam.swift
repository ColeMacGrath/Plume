import AppKit
import SwiftUI

/// Lets the second page of a split cover the line that AppKit draws between both.
///
/// AppKit keeps that line in a view of its own above the pages and clips each side, and SwiftUI has no setting for either.
/// The divider stays in place and keeps its pointer and its drag.
struct SplitSeam: NSViewRepresentable {
    /// Whether both pages touch each other.
    let hidden: Bool

    /// Creates the view that finds its split.
    func makeNSView(context: Context) -> SplitSeamView { SplitSeamView() }

    /// Hides or shows the line.
    func updateNSView(_ view: SplitSeamView, context: Context) { view.hides = hidden }
}

/// An empty view inside one side of a split.
final class SplitSeamView: NSView {
    /// Whether the line is hidden.
    var hides = false { didSet { if hides != oldValue { apply() } } }

    /// Follows the view into another split.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        apply()
    }

    /// Repeats the choice, since AppKit can make a new divider.
    override func layout() {
        super.layout()
        apply()
    }

    /// Leaves every click to the page.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func apply() {
        var side: NSView = self
        while let parent = unsafe side.superview, !(parent is NSSplitView) { side = parent }
        guard let split = unsafe side.superview as? NSSplitView else { return }
        if side.clipsToBounds == hides { side.clipsToBounds = !hides }
        let line: CGFloat = hides ? 0 : 1
        for view in split.subviews where !split.arrangedSubviews.contains(view) && view.alphaValue != line {
            view.alphaValue = line
        }
    }
}
