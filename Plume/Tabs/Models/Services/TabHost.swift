import SwiftUI

/// What the sidebar’s list asks of the window around it.
///
/// The Mac changes the tabs at once. On iPad a page opens in a circle beside its row, so the window does it.
protocol TabHost: AnyObject {
    /// Moves a row, with the pointer on the Mac and with a finger or the pointer on iPad.
    associatedtype RowCarry: ViewModifier

    /// The tabs on screen.
    var tabs: TabsModel { get }
    /// Whether two pages stand above each other instead of side by side.
    var stacksPanes: Bool { get }
    /// Whether a menu offers to close every tab.
    var canCloseAll: Bool { get }

    /// Opens a row.
    ///
    /// - Parameter id: A tab in this window.
    func openRow(_ id: UUID)
    /// Closes the page of a row, while a pin keeps its place.
    ///
    /// - Parameter id: A tab in this window.
    func closeRow(_ id: UUID)
    /// Asks before it closes every tab.
    func askToCloseAll()
    /// Whether a tab can stand beside the page on screen now.
    ///
    /// - Parameter tab: A tab in this window.
    /// - Returns: False for the page itself and for a tab without a website.
    func canPlaceBeside(_ tab: Tab) -> Bool
    /// Puts a tab beside the page on screen.
    ///
    /// - Parameter id: A tab that ``canPlaceBeside(_:)`` accepts.
    func placeBeside(_ id: UUID)
    /// Separates the two tabs of a split.
    ///
    /// - Parameter id: Either of them.
    func part(_ id: UUID)
    /// Exchanges the two sides of a split.
    ///
    /// - Parameter id: Either of its tabs.
    func exchangeSides(_ id: UUID)
    /// Keeps a tab on the shelf, or takes it off.
    ///
    /// - Parameter id: A tab in this window.
    func togglePinned(_ id: UUID)
    /// Shows the name, icon and address of a pin.
    ///
    /// - Parameter pin: A pin that can change.
    func editPin(_ pin: Tab)
    /// Makes a row movable.
    ///
    /// - Parameters:
    ///   - row: What the row shows now.
    ///   - dragging: Turns true while the row is on its way.
    ///   - leave: Gives the keyboard back to the page afterwards.
    /// - Returns: The modifier with the gestures of this platform.
    func carryRow(_ row: CarriedRow, dragging: Binding<Bool>, leave: @escaping () -> Void) -> RowCarry
}

/// The row that a person moves.
struct CarriedRow {
    /// Its tab.
    let tab: Tab
    /// The name it shows, which is never evidence of the site’s identity.
    let caption: String
    /// Whether it may go to another place now.
    let movable: Bool
}
