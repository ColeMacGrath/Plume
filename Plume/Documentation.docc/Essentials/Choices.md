# Choices

What the owner decided, what is only suggested, and what is still open.

## Overview

"Chosen" is final unless the owner changes it. "Suggested" came from planning and was not confirmed. Ask before relying on it.

### Chosen

**The app**
- Name: Plume. Icon: orange light behind a pane of dark glass, as a layered Liquid Glass icon (`Plume/Resources/Plume.icon`).
- Pure WebKit. Native interface: no web view for any of it, and no web view inside another.
- Apple silicon only, macOS 26 or newer. Personal use, not the App Store.
- Apple's Enhanced Security hardening is on.
- Code is sorted by flow, the way the owner organizes their own apps: `Models`, `Views/Sub Views`, `General Views`, `Utilities`. See <doc:FolderStructure>.
- Unit tests and UI tests are part of every step. See <doc:Testing>.
- Documentation, in the code and in this catalog, is part of every change and never optional. See <doc:Documenting>.
- The repository is public. Nothing private goes in it. See <doc:Repository>.
- Commits carry the name ColeMacGrath. The license is MIT.
- The bundle identifier is `com.moisesCordova.Plume`. The Debug build is a separate app, Plume Debug, with `.debug` at the end, so tests never
  touch real browsing.
- A free personal team signs the app, never a work team. Its identifier stays in `Local.xcconfig`.
- No telemetry. Power efficient. A launch fast enough that the Dock icon barely bounces.

**The window (the "Smoke" look)**
- One dark smoked-glass sidebar: words with a small site icon on the left. Drawn by us, because the standard sidebar doesn't fit.
- Pinned tabs on top, a thin line, then the other open tabs. No folder section and no "Today" section.
- Pinned and open: bright text, icon in color. Pinned and not open: light gray.
- Closing a tab that isn't pinned removes it from the list.
- The address lives in the sidebar. There is no top bar.
- With the sidebar hidden, the page fills the whole window. The pointer at the left edge slides the sidebar over the page.
- Light and dark.

**The start page (the "shelf")**
- The desktop shows through, with the space's name, the date, a search bar and one row of site icons.
- The row magnifies under the pointer like the Dock. The name appears above the icon.
- Opening a site from the shelf uses the genie effect.

**The command bar**
- Command-T. Words search Google, an address opens the page, and it finds open tabs, history and bookmarks.

**Features**
- Tabs: spaces, pinned tabs, auto-archive, split view, recent tab switcher, nested tabs, search inside open tabs.
- Getting around: Peek, mini window, link rules, custom shortcuts, two-finger back, pinch to see all tabs, page zoom.
- Reading and media: floating video, dark mode for any site.
- Page tools: full-page screenshot, the Mac's share menu, downloads window. PDFs download and open in the Mac's own app.
- Feel: colors that follow the page, a theme for each space, full page mode, trackpad haptics.
- iCloud sync.
- Reuse of the Safari extensions already on the Mac (uBlock Origin Lite and SponsorBlock at planning time).

**Privacy**
- Plume has no password manager integration. Enter passwords manually when needed. Plume never reads or stores them.
- Fingerprinting: uBlock Origin Lite plus WebKit's own protection, with a switch per site. No scripts that fake values.
- Site notifications only while that site's tab is open.
- Private WebKit switches are allowed for dark mode and for fingerprinting protection.

### Suggested, not confirmed

- The genie runs only when opening from the shelf and going back to it, about half a second. Sidebar tabs and Command-T are instant.
- Command-1 to Command-8 open the shelf's icons. A dot marks the ones already open.
- Dark mode for sites is on only when the Mac is dark, with a list of sites where it is off.
- Nesting is limited to one level.
- A privacy panel for each site. Only the visible tab loads at launch.
- In the first seconds after launch, before uBlock's lists work, Plume's own small block list protects pages, instead of making the first page wait.
- The list of flows in <doc:FolderStructure>: which features get their own folder, and their names.
- Web view choice: `WKWebView` instead of SwiftUI's newer `WebView`. See <doc:Architecture>.

### Open: the owner decides

| Question | Needed by step |
|---|---|
| Which languages? English is first. Adding another later is easy, because all text is in one catalog. | 3.1 |
| Do pinned tabs get folders? Chosen early, then the folder section was removed from the sidebar. | 3.2 |
| Will there be a paid Apple developer membership? The team chosen in 0.1 is free, and iCloud sync needs a paid one. | 7.1 |

### Dropped

Throwaway tabs, reader mode, Web Inspector, import from Safari or Brave, "Pick up again" on the start page, the other start page designs,
and the "grow" opening.

### Known limits

- Passkeys need an entitlement Apple gives to organizations, so expect them to fail on many sites.
- Heavy sites, such as video calls, run about as well as they do in Safari. The engine is the same.
- Web push for closed sites is not available to apps like this.
- No browser can hide everything: the IP address, time zone and language stay visible to sites.

### Pinch and floating video in Lab

- **Pinch to see tabs — yes, with a limit.** A replay at normal size starts fading the page on the first inward change. A pinch that starts zoomed in stays with page zoom. Lift and pinch again to see the tabs. Physical trackpad delivery and display timing still need a hands-on check.
- **Floating video — no for the two local samples on macOS 27.3.** WebKit disabled Enter Picture in Picture while playing both a movie file and a video in a page. The result is limited to these samples. Step 6.10 needs another check before promising this feature.

### Signing in on a simulated site

On macOS 27.3, the Apple Passwords app contained no bundled Safari web extension for Lab to load. Apple's [extension guide](https://support.apple.com/guide/passwords/get-extensions-mchlf7ac261e/mac) describes browser-specific downloads.

After focusing each empty field, XCUIAutomation counted zero popovers and zero sheets belonging to Lab. System-owned prompts and inline suggestions were outside that check. The experiment created no saved login. This does not establish what happens on a real site with a saved login. Both the platform authenticator and passkey AutoFill reported unavailable. A request for a random credential ID ended with `NotAllowedError`.

Apple's [web view guidance](https://developer.apple.com/documentation/authenticationservices/supporting-passkeys) requires an associated domain for ordinary web views. The [browser entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.web-browser.public-key-credential) for arbitrary sites requires an organization and Apple approval. The personal build lacks it. Use a browser that supports the site for passkey-only sign-in. A session there does not automatically transfer to Plume.
