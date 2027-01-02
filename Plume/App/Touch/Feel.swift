import SwiftUI

/// The feel the owner chose: liquid, with a small pop.
///
/// Change the numbers here to try another one.
enum Feel {
    /// Hold this long, or slide, and a button opens its strip.
    ///
    /// A quicker touch is a tap.
    static let hold = Duration.milliseconds(160)
    /// How long a finger rests on a tab of the sidebar before it lifts the tab instead of pulling it.
    static let rest: TimeInterval = 0.35
    /// A finger that moves less than this has not moved.
    static let slop: CGFloat = 9
    /// How far the page scrolls before the bar shrinks, or comes back.
    static let hideAfter: CGFloat = 26
    /// Pull this far and letting go does something.
    static let pullArmed: CGFloat = 56
    /// The same for the swipe from the edge.
    static let edgeArmed: CGFloat = 74
    /// Hold a site on the shelf still this long to edit it.
    static let edit = Duration.milliseconds(450)
    /// A site comes off the shelf this far from it, and letting go removes it from here on.
    static let shelfLift: CGFloat = 26
    /// How far from the shelf letting go removes a site.
    static let shelfRemove: CGFloat = 72
    /// A push this fast across the shelf, in points per second, turns its page.
    static let shelfPush: CGFloat = 650
    /// A moved site this close to the side of the shelf turns its page after a moment.
    static let shelfSide: CGFloat = 22
    /// That moment.
    static let shelfTurn = Duration.milliseconds(650)
    /// A tab dragged this far from the buttons comes out of the strip, for a split.
    static let carryStart: CGFloat = 190
    /// A pinned site this close to an edge of the page opens on that half, as a part of the page.
    static let splitEdge: CGFloat = 0.2
    /// The way back to the middle needs a little more.
    static let splitSlack: CGFloat = 0.08
    /// An item dragged this far from its button turns into what stands behind it, such as Close all tabs.
    static let furtherStart: CGFloat = 150
    /// The way back needs a little more, so an unsteady finger doesn't switch between both.
    static let furtherSlack: CGFloat = 16
    /// How much higher that second item pops, to stay clear of the finger.
    static let furtherLift: CGFloat = 76
    /// Pulling back against the pop cancels.
    ///
    /// This far from the start, or from an item held for Edit.
    static let pullBack: CGFloat = 22
    /// The same distance once a site is held for editing.
    static let editPullBack: CGFloat = 28
    /// A finger that has been in the strip cancels this close to the line of the buttons.
    static let backLine: CGFloat = 26
    /// The way out again needs a little more, so an unsteady finger doesn't switch between both.
    static let backSlack: CGFloat = 14
    /// How far a tab must slide before lifting the finger closes it.
    /// - Parameter width: Width of the preview, or its half of a split, in points.
    /// - Returns: Half its width, keeping the swipe deliberate on phones and within reach on iPad.
    static func cardClose(_ width: CGFloat) -> CGFloat { min(96, max(44, width / 2)) }

    /// How long the bar offers to undo a close.
    static let undoTime = Duration.milliseconds(4500)
    /// How long a short message stays.
    static let toastTime = Duration.milliseconds(1400)
    /// Side of the button for a file on its way.
    static let download: CGFloat = 44
    /// Side of the ring in it.
    static let downloadRing: CGFloat = 26
    /// The widest that button gets while it names the file.
    static let downloadOpen: CGFloat = 300
    /// Its least height then.
    static let downloadTall: CGFloat = 54
    /// How far a new file rises before it falls into that button.
    static let flightLift: CGFloat = 90
    /// The longest time between two taps that belong together.
    static let doubleTap = Duration.milliseconds(360)
    /// Glass closer than this flows together.
    ///
    /// Small at rest, so the buttons stay apart.
    static let restSpacing: CGFloat = 8
    /// The same while the strip is open.
    static let openSpacing: CGFloat = 34
    /// The same beside the camera of an iPhone Duo, where everything stands closer together.
    static let railSpacing: CGFloat = 14

    /// The glass of the bar.
    static let drop = Animation.spring(response: 0.42, dampingFraction: 0.72)
    /// The address returns once the last row of More has faded out.
    static let addressReturn = Animation.easeOut(duration: 0.10).delay(0.18)
    /// A chosen item returning to its button.
    static let flight = Animation.spring(response: 0.46, dampingFraction: 0.86)
    /// The item that pops out under the finger.
    static let key = Animation.spring(response: 0.26, dampingFraction: 0.72)
    /// Something that hangs on the finger.
    static let follow = Animation.interactiveSpring(response: 0.16, dampingFraction: 0.86)
    /// A page that travels.
    static let page = Animation.spring(response: 0.44, dampingFraction: 0.86)
    /// The circle that opens the next page.
    static let circle = Animation.timingCurve(0.42, 0, 0.9, 0.75, duration: 0.5)
    /// A short fade, for people who asked for less motion.
    static let calm = Animation.easeOut(duration: 0.18)
}
