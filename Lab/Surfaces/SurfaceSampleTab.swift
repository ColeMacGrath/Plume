import SwiftUI

/// One sample row in the sidebar preview.
struct SurfaceSampleTab: Identifiable, Equatable {
    /// Stable row identifier.
    let id: String
    /// Tab title.
    let title: String
    /// SF Symbol name for the site icon.
    let symbol: String
    /// Icon tile color when open.
    let color: Color
    /// Whether the tab is currently open (bright) or sleeping/closed (muted).
    let isOpen: Bool
    /// Whether the tab is highlighted when a website is active.
    let isDefaultSelected: Bool
    /// Whether the row is indented as a nested tab.
    let isNested: Bool

    /// Pinned rows.
    static let pinned: [Self] = [
        .init(
            id: "mail", title: "Mail", symbol: "envelope.fill", color: Color(red: 0.24, green: 0.50, blue: 0.85),
            isOpen: true, isDefaultSelected: false, isNested: false),
        .init(
            id: "cal", title: "Calendar", symbol: "calendar", color: Color(red: 0.85, green: 0.33, blue: 0.29),
            isOpen: false, isDefaultSelected: false, isNested: false),
        .init(
            id: "music", title: "Music", symbol: "music.note", color: Color(red: 0.76, green: 0.25, blue: 0.49),
            isOpen: true, isDefaultSelected: false, isNested: false),
        .init(
            id: "maps", title: "Maps", symbol: "mappin.and.ellipse", color: Color(red: 0.18, green: 0.56, blue: 0.51),
            isOpen: false, isDefaultSelected: false, isNested: false),
        .init(
            id: "stays", title: "Stays", symbol: "house.fill", color: Color(red: 0.54, green: 0.35, blue: 0.24),
            isOpen: false, isDefaultSelected: false, isNested: false),
        .init(
            id: "trains", title: "Trains", symbol: "tram.fill", color: Color(red: 0.24, green: 0.43, blue: 0.54),
            isOpen: false, isDefaultSelected: false, isNested: false),
    ]

    /// Open rows.
    static let open: [Self] = [
        .init(
            id: "tide", title: "Winter in the tide pools", symbol: "water.waves",
            color: Color(red: 0.12, green: 0.50, blue: 0.53), isOpen: true, isDefaultSelected: true, isNested: false),
        .init(
            id: "stars", title: "How sea stars heal", symbol: "star.fill",
            color: Color(red: 0.79, green: 0.38, blue: 0.25), isOpen: true, isDefaultSelected: false, isNested: true),
        .init(
            id: "tables", title: "December tide tables", symbol: "moon.fill",
            color: Color(red: 0.20, green: 0.34, blue: 0.55), isOpen: true, isDefaultSelected: false, isNested: true),
        .init(
            id: "film", title: "Film scans, roll 12", symbol: "film",
            color: Color(red: 0.42, green: 0.38, blue: 0.35), isOpen: true, isDefaultSelected: false, isNested: false),
        .init(
            id: "rye", title: "Overnight rye", symbol: "sun.max.fill",
            color: Color(red: 0.66, green: 0.45, blue: 0.17), isOpen: true, isDefaultSelected: false, isNested: false),
    ]
}
