#if DEBUG
    import AppKit

    /// What a UI test can ask of Plume Debug with launch arguments.
    ///
    /// None of it is in the app for daily use.
    enum UITestOptions {
        /// An offline layout workload with 8,000 decorative tiles and no network or scripts.
        static var shore: String {
            let tiles = String(repeating: "<i></i>", count: 8000)
            return """
                <!doctype html><html lang="en"><meta name="color-scheme" content="light dark">
                <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
                <title>Winter in the tide pools</title>
                <style>
                body{margin:0;font:18px/1.55 system-ui;background:light-dark(white,#101b1f);color:light-dark(#12282c,#ecf4f4)}
                header{height:31vh;overflow:hidden;position:relative;background:
                radial-gradient(ellipse 53% 58% at 45% 65%,#56b5ae 0 28%,#399d9f 29% 49%,#227e83 50% 70%,#143b40 71% 83%,#293b43 84%)}
                header:after{content:'';position:absolute;left:62%;top:33%;width:20vh;aspect-ratio:1;transform:rotate(14deg);
                background:radial-gradient(circle,#ffcea7 5%,transparent 6%) 0 0/20% 20%,#ed7955;
                clip-path:polygon(50% 0,62% 32%,100% 36%,70% 60%,81% 99%,50% 75%,15% 97%,25% 60%,0 36%,37% 31%)}
                main{max-width:42em;margin:7vh auto;padding:0 8%}h1{font-size:clamp(1.8em,4vw,2.5em);letter-spacing:-.04em}
                p:first-of-type{font-weight:500;font-size:1.12em;opacity:.78}h2{font-size:1.35em;margin-top:1.6em}
                @media (max-height:720px){header{height:22vh}main{margin:4vh auto}h1{font-size:1.8em}h2{margin-top:1em}}
                aside{display:grid;grid-template-columns:repeat(auto-fill,minmax(24px,1fr));gap:3px;padding:1rem}
                i{aspect-ratio:1;border-radius:48% 24%;background:#358981}i:nth-child(3n){background:#c37a5b}i:nth-child(5n){opacity:.65}
                </style><header></header><main><h1>Winter in the tide pools</h1>
                <p>When storms arrive, the smallest animals on the shore hold on and wait.</p>
                <p>Look near the edge of the pool. Anemones fold their arms as the tide goes out. When a wave reaches them, they open again.</p>
                <h2>Go before low water</h2><p>Watch the water for a few minutes before stepping onto the rocks. A dry ledge can fill with foam in seconds.</p>
                <h2>Colors of the shore</h2></main><aside aria-hidden="true">\(tiles)</aside></html>
                """
        }

        /// Opens every window light or dark when a test asks for it with `-uitest-appearance light` or `dark`.
        ///
        /// Only this app changes. Apple's `XCUIDevice` can do it too, but it switches the whole Mac, which would stay that way
        /// after a test that stops halfway. Without the argument, or with another word, Plume follows the Mac as always.
        static func applyAppearance() {
            switch UserDefaults.standard.string(forKey: "uitest-appearance") {
            case "light": NSApplication.shared.appearance = NSAppearance(named: .aqua)
            case "dark": NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
            default: break
            }
        }
    }
#endif
