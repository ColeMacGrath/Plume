import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// One card of all tabs: a tab alone, or both halves of a split.
struct CardGroup: Identifiable {
    /// The room between both halves.
    static let gap: CGFloat = 4
    /// One tab, or two in the order of the window.
    let tabs: [TouchTab]

    /// The left or upper tab.
    var first: TouchTab { tabs[0] }
    /// The identity of the card.
    var id: UUID { first.id }
    /// Whether the card holds two tabs.
    var isSplit: Bool { tabs.count > 1 }

    /// Whether a tab stands on this card.
    func contains(_ tab: TouchTab) -> Bool { tabs.contains { $0 === tab } }
}

/// The card under a finger on its way to another one.
///
/// It carries only the identity of the tab and never leaves Plume, so no other app learns about a site.
nonisolated struct CarriedCard: Codable, Identifiable, Transferable {
    /// The tab.
    let id: UUID

    /// Visible to Plume alone.
    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .data).visibility(.ownProcess)
    }
}
