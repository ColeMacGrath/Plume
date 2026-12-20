import SwiftUI

/// A synthetic shelf item with no associated website or navigation.
struct ShelfSample: Identifiable, Equatable {
    /// The name under the icon, which is also the page's title.
    let title: String
    /// The system symbol on the icon.
    let symbol: String
    /// The site's color, as six hexadecimal digits that don't start with 0.
    let hex: UInt32
    /// Whether the site currently has an open tab, shown as a dot below its icon.
    let isOpen: Bool

    var id: String { title }

    /// The site's color.
    var color: Color {
        Color(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    /// Stable sample order for keyboard and pointer comparisons.
    static let all = [
        ShelfSample(title: "Mail", symbol: "envelope", hex: 0x3D7FD9, isOpen: true),
        ShelfSample(title: "Calendar", symbol: "calendar", hex: 0xD9534A, isOpen: false),
        ShelfSample(title: "Music", symbol: "music.note", hex: 0xC2417C, isOpen: true),
        ShelfSample(title: "Maps", symbol: "mappin.and.ellipse", hex: 0x2F8F83, isOpen: false),
        ShelfSample(title: "Stays", symbol: "house", hex: 0x8A5A3C, isOpen: false),
        ShelfSample(title: "Trains", symbol: "tram", hex: 0x3C6E8A, isOpen: false),
        ShelfSample(title: "Darkroom", symbol: "film", hex: 0x6B6259, isOpen: false),
        ShelfSample(title: "Kitchen", symbol: "sun.max", hex: 0xA8742C, isOpen: false),
    ]
}
