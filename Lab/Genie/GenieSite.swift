import SwiftUI

/// A made-up website on the shelf.
///
/// It's the same list as in the approved pictures.
struct GenieSite: Identifiable, Equatable {
    /// The name under the icon, which is also the page's title.
    let title: String
    /// The system symbol on the icon.
    let symbol: String
    /// The site's color, as six hexadecimal digits that don't start with 0.
    let hex: UInt32
    /// The sentence on its page.
    let sentence: String
    /// Whether the site currently has an open tab, shown as a dot below its icon.
    let isOpen: Bool

    var id: String { title }

    /// The site's color.
    var color: Color {
        Color(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    /// The page, in light and dark.
    ///
    /// It has no script and loads nothing.
    var page: String {
        """
        <!doctype html><html lang="en"><meta charset="utf-8"><title>\(title)</title>
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'">
        <style>
        :root{color-scheme:light dark}
        body{margin:0;background:light-dark(#fbfcfc,#0f1a1c);font:20px -apple-system;color:light-dark(#4c5f66,#b4c4c7)}
        header{background:#\(String(hex, radix: 16));height:252px;position:relative}
        h1{margin:0;position:absolute;left:56px;bottom:30px;color:#fff;font-size:44px;letter-spacing:-1.1px}
        main{padding:46px 56px}p{margin:0 0 24px}
        section{display:grid;grid-template-columns:repeat(3,1fr);gap:16px}
        section div{height:230px;border-radius:14px;background:light-dark(#eef2f2,#1a2629)}
        </style>
        <header><h1>\(title)</h1></header>
        <main><p>\(sentence)</p><section><div></div><div></div><div></div></section></main></html>
        """
    }

    /// The eight sites on the shelf.
    static let all = [
        GenieSite(
            title: "Mail", symbol: "envelope", hex: 0x3D7FD9, sentence: "Four unread, none of them urgent.",
            isOpen: true),
        GenieSite(
            title: "Calendar", symbol: "calendar", hex: 0xD9534A, sentence: "Dinner with Ana at eight.", isOpen: false),
        GenieSite(
            title: "Music", symbol: "music.note", hex: 0xC2417C, sentence: "Back to the album from this morning.",
            isOpen: true),
        GenieSite(
            title: "Maps", symbol: "mappin.and.ellipse", hex: 0x2F8F83, sentence: "Your saved places, close to home.",
            isOpen: false),
        GenieSite(
            title: "Stays", symbol: "house", hex: 0x8A5A3C, sentence: "Three places saved, all with breakfast.",
            isOpen: false),
        GenieSite(title: "Trains", symbol: "tram", hex: 0x3C6E8A, sentence: "The 9:12 is on time.", isOpen: false),
        GenieSite(
            title: "Darkroom", symbol: "film", hex: 0x6B6259, sentence: "Thirty-six frames, two worth printing.",
            isOpen: false),
        GenieSite(
            title: "Kitchen", symbol: "sun.max", hex: 0xA8742C, sentence: "Mix tonight, bake before breakfast.",
            isOpen: false),
    ]
}
