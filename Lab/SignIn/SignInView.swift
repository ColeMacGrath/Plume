import SwiftUI
import WebKit

/// An offline form for checking which sign-in options WebKit offers.
struct SignInView: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let page = WKWebView(frame: .zero, configuration: configuration)
        guard let url = URL(string: "https://signin.plume.example/") else {
            page.loadHTMLString("<p>The sample address is invalid.</p>", baseURL: nil)
            return page
        }
        page.loadSimulatedRequest(URLRequest(url: url), responseHTML: Self.sample)
        return page
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}

    // Only this local page handles the request. It never reads either field or sends data back to Lab.
    private static let sample = """
        <!doctype html><html lang="en">
        <meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy"
          content="default-src 'none'; form-action 'none'; base-uri 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'">
        <meta name="color-scheme" content="light dark">
        <title>Offline sign-in check</title>
        <style>
        body { font: 17px system-ui; max-width: 30em; margin: 6vh auto; padding: 1.5em }
        input,button { font: inherit; padding: .45em; display: block; margin: .3em 0 1em }
        input { width: 100%; box-sizing: border-box }
        </style>
        <h1>Offline sign-in check</h1>
        <p>Leave both fields empty. Never enter a real password or choose a saved account.</p>
        <form>
          <label>Username<input autocomplete="username webauthn"></label>
          <label>Password<input type="password" autocomplete="current-password"></label>
        </form>
        <p id="support" role="status">Checking passkey support…</p>
        <button type="button" id="check">Try a test passkey</button>
        <p id="result" role="status"></p>
        <script>
        const support = document.querySelector('#support');
        const check = document.querySelector('#check');
        const result = document.querySelector('#result');
        async function inspect() {
          if (!window.PublicKeyCredential || !navigator.credentials) {
            support.textContent = 'Passkeys unavailable';
            check.disabled = true;
            return;
          }
          try {
            const platform = await PublicKeyCredential.isUserVerifyingPlatformAuthenticatorAvailable();
            const conditional = await PublicKeyCredential.isConditionalMediationAvailable();
            support.textContent = 'Platform authenticator: ' + platform + '. Passkey AutoFill: ' + conditional + '.';
          } catch {
            support.textContent = 'Could not check passkey support.';
          }
        }
        check.addEventListener('click', async () => {
          check.disabled = true;
          result.textContent = 'Checking a random test ID…';
          const random = () => crypto.getRandomValues(new Uint8Array(32));
          try {
            await navigator.credentials.get({
              signal: AbortSignal.timeout(5000),
              publicKey: {challenge: random(), rpId: location.hostname,
                allowCredentials: [{type: 'public-key', id: random(), transports: ['internal']}]}
            });
            result.textContent = 'Request completed.';
          } catch (error) {
            result.textContent = 'Request ended: ' + error.name;
          } finally {
            check.disabled = false;
          }
        });
        inspect();
        </script></html>
        """
}

#Preview { SignInView() }
