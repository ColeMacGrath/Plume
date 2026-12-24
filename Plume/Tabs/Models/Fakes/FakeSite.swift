#if DEBUG
    import AppKit

    /// Offline sites for judging the sidebar by eye, drawn from system symbols and simulated documents.
    enum FakeSite {
        private static let sites: [(host: String, title: String, symbol: String, color: NSColor, tone: String)] = [
            ("mail", "Mail", "envelope.fill", .systemBlue, "#2f6fd6"),
            ("calendar", "Calendar", "calendar", .systemRed, "#c8453b"),
            ("music", "Music", "music.note", .systemPink, "#c43a6b"),
            ("maps", "Maps", "map.fill", .systemGreen, "#2f8a55"),
            ("stays", "Stays", "bed.double.fill", .systemOrange, "#b9692a"),
            ("trains", "Trains", "tram.fill", .systemTeal, "#267f86"),
            ("tidewater", "Winter in the tide pools", "water.waves", .systemCyan, "#1f7f95"),
            ("stars", "How sea stars heal", "star.fill", .systemOrange, "#c07a22"),
            ("tides", "December tide tables", "moon.stars.fill", .systemIndigo, "#4a4fb0"),
            ("film", "Film scans, roll 12", "film.fill", .systemPurple, "#7d47a8"),
            ("rye", "Overnight rye", "birthday.cake.fill", .systemBrown, "#8a6242"),
        ]

        /// Whether this launch shows the sample sites.
        static var active: Bool { CommandLine.arguments.contains("-uitest-showcase") }

        /// Builds the simulated document of one sample destination.
        ///
        /// - Parameter authority: The host of the sample tab.
        /// - Returns: A document without external resources, or nil for any other host.
        static func document(_ authority: String?) -> String? {
            guard active, let site = sites.first(where: { "\($0.host).example" == authority }) else { return nil }
            let cards = (1...6).map { "<li><b>\(site.title) \($0)</b><span>Offline sample</span></li>" }.joined()
            return """
                <!doctype html><html lang="en"><meta name="color-scheme" content="light dark">
                <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
                <title>\(site.title)</title>
                <style>
                body {margin:0;font:17px/1.5 system-ui;background:light-dark(white,#15191d);color:light-dark(#16191c,#eef1f3)}
                header {padding:72px 56px 48px;color:white;background:linear-gradient(135deg,\(site.tone),color-mix(in oklab,\(site.tone),black 45%))}
                h1 {margin:0;font-size:44px;letter-spacing:-.02em} p {margin:8px 0 0;opacity:.85}
                ul {list-style:none;margin:0;padding:40px 56px;display:grid;gap:16px;grid-template-columns:repeat(auto-fill,minmax(220px,1fr))}
                li {padding:20px;border-radius:14px;background:light-dark(#f2f4f5,#20262b);display:grid;gap:4px} span {opacity:.7}
                </style>
                <header><h1>\(site.title)</h1><p>\(site.host).example</p></header><ul>\(cards)</ul></html>
                """
        }

        /// Draws the picture of one sample destination.
        ///
        /// - Parameter index: The destination’s position in the sample list.
        /// - Returns: A small custom icon, or nil past the end of the list.
        static func artwork(_ index: Int) async -> PinArtwork? {
            guard sites.indices.contains(index) else { return nil }
            let site = sites[index]
            let style = NSImage.SymbolConfiguration(pointSize: 44, weight: .semibold)
                .applying(.init(paletteColors: [site.color]))
            guard
                let symbol = NSImage(systemSymbolName: site.symbol, accessibilityDescription: nil)?
                    .withSymbolConfiguration(style)
            else { return nil }
            let side: CGFloat = 64
            let picture = NSImage(size: NSSize(width: side, height: side), flipped: false) { bounds in
                let scale = min(1, side / max(symbol.size.width, symbol.size.height))
                let size = NSSize(width: symbol.size.width * scale, height: symbol.size.height * scale)
                symbol.draw(
                    in: NSRect(
                        x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2, width: size.width,
                        height: size.height))
                return true
            }
            guard let image = unsafe picture.cgImage(forProposedRect: nil, context: nil, hints: nil),
                let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
            else { return nil }
            return await PinArtwork.thumbnail(data)
        }
    }
#endif
