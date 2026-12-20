import SwiftUI

/// The window-local gesture and selection state shared by the overview and native commands.
@Observable final class TabOverview {
    /// The current presentation, absent while reading.
    private(set) var token: UUID?
    /// Progress received directly from the trackpad, absent after release.
    private(set) var tracking: CGFloat?
    /// Whether the native document still owns the gesture, independent of the current progress.
    private(set) var isTracking = false
    /// The requested destination after lifting the fingers.
    private(set) var expanding = false
    /// The card that should grow back to the document frame.
    private(set) var destination: UUID?

    /// Begins a keyboard presentation, or returns to the current page.
    func toggle() {
        if token != nil { choose(nil); return }
        token = UUID()
        expanding = true
    }

    /// Receives the native document's interactive gesture.
    ///
    /// - Parameters:
    ///   - value: A normalized position from page to overview.
    ///   - ended: Whether the gesture has ended or been cancelled.
    func pinch(_ value: CGFloat, ended: Bool) {
        if token == nil {
            guard value > 0 else { return }
            token = UUID()
            isTracking = true
        } else if !isTracking {
            return
        }
        tracking = value
        if ended {
            expanding = value >= 0.5
            tracking = nil
            isTracking = false
        }
    }

    /// Requests dismissal after a selection or Escape.
    ///
    /// - Parameter id: The chosen tab or nil to stay on the current page.
    func choose(_ id: UUID?) {
        guard token != nil, destination == nil else { return }
        destination = id
        tracking = nil
        isTracking = false
        expanding = false
    }

    /// Invalidates any in-flight presentation and releases the gesture.
    func reset() {
        token = nil
        tracking = nil
        isTracking = false
        expanding = false
        destination = nil
    }
}

/// A fixed amount of layout work regardless of the number of open tabs.
struct OverviewLayout {
    /// The size of the document area.
    let size: CGSize
    /// The number of visible columns.
    var columns: Int { size.width >= 960 ? 3 : 2 }
    /// Number of cards on one page.
    var capacity: Int { columns * (size.height >= 710 ? 3 : 2) }

    /// Returns a card's destination relative to the document.
    ///
    /// - Parameter index: A zero-based position in the full list.
    /// - Returns: A frame in the currently visible grid.
    func frame(at index: Int) -> CGRect {
        let gap = Theme.margin
        let rows = capacity / columns
        let width = max(1, (size.width - gap * CGFloat(columns + 1)) / CGFloat(columns))
        let height = max(1, (size.height - Theme.header - gap * CGFloat(rows + 1)) / CGFloat(rows))
        let slot = index % capacity
        return CGRect(
            x: gap + CGFloat(slot % columns) * (width + gap),
            y: Theme.header + gap + CGFloat(slot / columns) * (height + gap),
            width: width, height: height)
    }
    /// The interactive frame at the current position of the fingers.
    /// - Parameters:
    ///   - index: The card being placed.
    ///   - anchor: The card that expands to fill the document.
    ///   - progress: A fraction from the document to the grid.
    /// - Returns: The interpolated frame, with neighboring cards moving into view.
    func frame(at index: Int, anchor: Int, progress: CGFloat) -> CGRect {
        let target = frame(at: index)
        let active = frame(at: anchor)
        let start: CGRect
        if index == anchor {
            start = CGRect(origin: .zero, size: size)
        } else {
            let x = target.midX - active.midX
            let y = target.midY - active.midY
            start = target.offsetBy(dx: x, dy: y)
        }
        return CGRect(
            x: start.minX + (target.minX - start.minX) * progress,
            y: start.minY + (target.minY - start.minY) * progress,
            width: start.width + (target.width - start.width) * progress,
            height: start.height + (target.height - start.height) * progress)
    }

}
