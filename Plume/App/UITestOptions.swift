#if DEBUG
    import AppKit

    /// What a UI test can ask of Plume Debug with launch arguments.
    ///
    /// None of it is in the app for daily use.
    enum UITestOptions {
        /// Creates and uses a passkey, then checks its signature.
        ///
        /// The Debug engine serves the same page in Chromium.
        static let passkey = """
            <title>Loading</title>
            <script>const early = !String(navigator.credentials.create).includes('native code');</script>
            <meta name="color-scheme" content="light dark"><style>body{font:16px system-ui;margin:40px}button,input{font:inherit;padding:8px;width:220px;display:block;
            margin-bottom:14px}</style><button id="make">Make</button><button id="use">Use</button>
            <input autocomplete="username webauthn" placeholder="Name"><script>
            const random = () => crypto.getRandomValues(new Uint8Array(32));
            let saved, waiting = new AbortController();
            async function check(answer, challenge) {
              const client = JSON.parse(new TextDecoder().decode(answer.response.clientDataJSON));
              const sent = btoa(String.fromCharCode(...challenge)).replaceAll('+', '-').replaceAll('/', '_').replaceAll('=', '');
              if (client.challenge !== sent || client.origin !== location.origin || client.type !== 'webauthn.get') return false;
              const signed = new Uint8Array([...new Uint8Array(answer.response.authenticatorData),
                ...new Uint8Array(await crypto.subtle.digest('SHA-256', answer.response.clientDataJSON))]);
              // Web Crypto wants the two numbers side by side, not DER.
              const der = new Uint8Array(answer.response.signature), parts = [];
              for (let at = 2; at < der.length; at += 2 + der[at + 1]) {
                const number = [...der.slice(at + 2, at + 2 + der[at + 1])];
                while (number.length > 32) number.shift();
                while (number.length < 32) number.unshift(0);
                parts.push(...number);
              }
              const key = await crypto.subtle.importKey('spki', saved.response.getPublicKey(),
                {name: 'ECDSA', namedCurve: 'P-256'}, false, ['verify']);
              return answer instanceof PublicKeyCredential &&
                crypto.subtle.verify({name: 'ECDSA', hash: 'SHA-256'}, key, new Uint8Array(parts), signed);
            }
            async function use(options) {
              const challenge = random();
              const answer = await navigator.credentials.get({publicKey: {challenge}, ...options});
              document.title = await check(answer, challenge) ? (options.mediation ? 'Picked' : 'Verified') : 'Wrong';
            }
            const fail = error => { if (error.name !== 'AbortError') document.title = error.name; };
            document.querySelector('#make').onclick = () => navigator.credentials.create({publicKey: {
              challenge: random(), rp: {name: 'Field station'}, user: {id: new Uint8Array([1, 2]), name: 'robin', displayName: ''},
              pubKeyCredParams: [{type: 'public-key', alg: -7}],
              excludeCredentials: saved ? [{type: 'public-key', id: saved.rawId}] : []
            }}).then(value => {
              saved = value; document.title = 'Created';
              use({mediation: 'conditional', signal: waiting.signal}).catch(fail);
            }).catch(fail);
            document.querySelector('#use').onclick = () => { waiting.abort(); use({}).catch(fail); };
            requestAnimationFrame(() => requestAnimationFrame(async () => {
              document.title = early && await PublicKeyCredential.isConditionalMediationAvailable() ? 'Ready' : 'Missing';
            }));
            </script>
            """
        /// A made-up sign-in page with the same fields as the engine's own login fixture.
        static let login = """
            <!doctype html><html lang="en"><title>Loading</title><meta name="color-scheme" content="light dark">
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; base-uri 'none'">
            <style>html{min-height:100%;background:repeating-linear-gradient(115deg,#0e7490 0 70px,#f59e0b 70px 130px,#fbeed3 130px 210px,#7c2d5b 210px 270px)}h1{width:max-content;padding:4px 12px;background:Canvas}body{font:16px system-ui;margin:40px}form{display:grid;gap:14px;width:300px}input,button{font:inherit;padding:8px}
            </style><h1>Field station</h1><main></main><script>
            const area = document.querySelector('main');
            function open() {
                area.innerHTML = `<form><input name="search" type="search" placeholder="Search"><input name="user"
                    autocomplete="username" placeholder="Name"><input name="pass" type="password" placeholder="Password">
                    <button>Sign in</button></form>`;
                const form = area.firstChild;
                form.oninput = () => { document.title = `Filled ${form.user.value} ${form.pass.value.length}`; };
                form.onsubmit = event => {
                    event.preventDefault();
                    area.innerHTML = '<button>Sign out</button>';
                    area.firstChild.onclick = () => { open(); document.title = 'Ready'; };
                    document.title = 'Signed in';
                };
            }
            requestAnimationFrame(() => requestAnimationFrame(() => { open(); document.title = 'Ready'; }));
            </script></html>
            """

        /// The offline companion article for two-page presentations.
        static let stars = """
            <!doctype html><html lang="en"><meta name="color-scheme" content="light dark">
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'">
            <title>How sea stars heal</title>
            <style>body{margin:0;background:light-dark(#fbf7f2,#261e21);color:light-dark(#432925,#f7ece8);
            font:18px/1.6 system-ui}section{padding:7%}header{height:31vh;display:grid;place-items:center;background:
            radial-gradient(ellipse at 35% 50%,#fca665 0 15%,#da6752 16% 28%,#863b45 29% 47%,#492438 48%)}
            h1{font-size:clamp(1.6em,6vw,2.2em);line-height:1.15;letter-spacing:-.04em}</style>
            <header></header><section>FIELD NOTES · 02<h1>How sea stars heal</h1>
            <p>Look for a short arm between two longer ones. Some sea stars can regrow a missing arm.</p>
            <p>Watch from the shore and leave the animal in the water.</p></section></html>
            """

        /// An offline layout workload with 8,000 decorative tiles and no network or scripts.
        static var shore: String {
            let tiles = String(repeating: "<i></i>", count: 8000)
            return """
                <!doctype html><html lang="en"><meta name="color-scheme" content="light dark">
                <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
                <meta name="theme-color" content="#00888e">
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
