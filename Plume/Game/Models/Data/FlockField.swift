import CoreGraphics

/// The layout of the game in one window.
///
/// The shader and the pointer use the same numbers, so the flock is always exactly under the finger. The path fills
/// the height of any window. Only its width is limited, to keep both lanes in view at once.
nonisolated struct FlockField: Equatable {
    /// The most pixels drawn for one frame.
    ///
    /// Larger windows are drawn a little coarser to save memory.
    static let mostPixels: CGFloat = 1_800_000

    /// The size of the view.
    let size: CGSize
    /// The middle of the path.
    let center: CGFloat
    /// Half of the width of the path at the flock's line.
    let half: CGFloat
    /// The camera that shows it.
    let camera: FlockCamera
    /// Where the controls go, below any overlapping window buttons.
    ///
    /// While an iPhone Duo is partly folded this is the half without the flock.
    let panel: CGRect
    /// The horizontal limits that keep the card over the middle of the path unless the device is partly folded.
    let card: CGRect

    /// Fits the path into a view.
    ///
    /// - Parameters:
    ///   - size: The size of the whole view.
    ///   - safe: The part without system controls, cameras and rounded corners.
    ///   - fold: The fold of a partly folded iPhone Duo, or nil. The path stays on one side of an upright fold.
    ///   - topOverlap: Height of the system corners that overlap the top of the safe area, in points.
    init(size: CGSize, safe: CGRect, fold: CGRect? = nil, topOverlap: CGFloat = 0) {
        // The path uses the whole width. Cameras and system controls only ever cover its empty corners.
        var room = CGRect(x: 0, y: safe.minY, width: size.width, height: safe.height)
        // Equal space on both sides keeps the card over the middle of the path.
        let side = max(safe.minX, size.width - safe.maxX)
        var card = size.width - 2 * side < 280 ? safe : safe.intersection(room.insetBy(dx: side, dy: 0))
        var panel = safe
        if let fold, fold.height > fold.width, fold.minX > safe.minX, fold.maxX < safe.maxX {
            panel.size.width = fold.minX - safe.minX
            card = panel
            room.origin.x = fold.maxX
            room.size.width = size.width - fold.maxX
        } else if let fold, fold.width > fold.height, fold.minY > safe.minY, fold.maxY < safe.maxY {
            // The path runs over a level fold, as if it lay on the lower half. The words stay above it.
            panel.size.height = fold.minY - safe.minY
            card.size.height = panel.height
        }
        // Only the controls move. The sheet and the finger still share the full view.
        let overlap = min(max(0, topOverlap), panel.height)
        self.panel = panel.divided(atDistance: overlap, from: .minYEdge).remainder
        self.card = card.divided(atDistance: overlap, from: .minYEdge).remainder
        self.size = size
        center = room.midX
        // The scene fills the space under the title bar and the clock too. Only the bottom has to stay free.
        room.size.height = max(safe.maxY, 1)
        room.origin.y = 0
        camera = FlockCamera(room: room, size: size)
        half = camera.half
    }

    /// Returns the place across the path under a horizontal position on the flock's line.
    ///
    /// - Parameter position: The position in the view.
    /// - Returns: The place, where -1 and 1 are the edges of the path.
    func place(at position: CGFloat) -> Float { Float((position - center) / half) }

    /// Returns the size of the picture for this view.
    ///
    /// - Parameter scale: The pixels in a point of the display.
    /// - Returns: The size in pixels, never more than ``mostPixels`` in total.
    func pixels(scale: CGFloat) -> CGSize {
        let full = size.width * size.height * scale * scale
        let fit = full > Self.mostPixels ? (Self.mostPixels / full).squareRoot() : 1
        return CGSize(
            width: max((size.width * scale * fit).rounded(), 1), height: max((size.height * scale * fit).rounded(), 1))
    }
}
