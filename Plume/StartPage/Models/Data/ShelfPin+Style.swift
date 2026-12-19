import SwiftUI

extension ShelfPin {
    /// A local symbol for an offline example, if one exists.
    var example: (symbol: String, tint: Int)? {
        #if DEBUG
            switch site {
            case "mail.example": return ("envelope", 0)
            case "calendar.example": return ("calendar", 1)
            case "music.example": return ("music.note", 2)
            case "maps.example": return ("mappin.circle", 3)
            case "stays.example": return ("house", 4)
            case "trains.example": return ("tram", 5)
            case "films.example": return ("film", 6)
            case "weather.example": return ("sun.max", 7)
            default: break
            }
        #endif
        return nil
    }

    /// A stable local color for the pin and the sheet it opens.
    var color: Color {
        let seed = site.utf8.prefix(48).reduce(0) { ($0 &* 31) &+ Int($1) }
        return Theme.shelfTiles[example?.tint ?? Int(seed.magnitude % UInt(Theme.shelfTiles.count))]
    }
}
