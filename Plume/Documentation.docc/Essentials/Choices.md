# Choices

Product decisions, supported configurations and known limitations.

## Overview

Use the linked flow articles for implementation details and supported interactions. Confirm changes to project scope with the maintainer.

### Project requirements

- Use post-quantum protection wherever possible for every encryption path. See <doc:Security> for the current inventory and the rules for new features.
- Private windows allow JavaScript and explicit downloads. Forget the browsing session when the window closes. Keep the files the user chose to download and their quarantine.

**The app**
- Name: Plume. Icon: a feather braided from three strands of colored glass, as a layered Liquid Glass icon (`Plume/Resources/Plume.icon`).
- WebKit by default with Chromium available per tab, site or space. Native interface: no web view for any of it, and no web view inside another.
- Two versions from one code base. The direct download needs an Apple silicon Mac with macOS 26 or newer and has every feature. The App Store version covers iPhone and iPad with iOS 27, and the Mac, without what App Review refuses. See <doc:AppStore> and <doc:TouchInterface>.
- Apple's Enhanced Security hardening is on.
- Organize code by flow using `Models`, `Views/Sub Views`, `General Views`, `Utilities`. See <doc:FolderStructure>.
- Use the shared workflow in <doc:Maintenance>. Run focused tests and widen coverage for shared behavior, security or uncertainty. See <doc:Testing>.
- Documentation, in the code and in this catalog, is part of every change and never optional. See <doc:Documenting>.
- The repository is public. Nothing private goes in it. See <doc:Repository>.
- Plume is distributed under the MIT license. Preserve the license and copyright when redistributing the code.
- Debug appends `.debug` to the bundle identifier to isolate development data. Configure a unique identifier and an individual signing team in the ignored `Local.xcconfig`. Keep organizational signing profiles out of local development.

- No telemetry. Power efficient. A launch fast enough that the Dock icon barely bounces.

**The window (the "Smoke" look)**
- English and Spanish for the native app and system permission descriptions.
- One smoked-glass sidebar with light and dark appearances: words with a small site icon on the left. A custom layout keeps the address and tabs together.
- Three sizes of one sidebar: full, icons only and hidden. The person drags its edge, and the size and width come back later. Names give way to icons before anything is cut off.
- Every ordinary window works like the first one, with the pins, history and sync of its space. Only open tabs belong to a window. Private windows are the ones that start with nothing.
- Pinned tabs on top, a thin line, then the other open tabs. No folder section and no "Today" section.
- Pinned and open: bright text, icon in color. Pinned and not open: gray. In the full sidebar pins are icon tiles, because people know them by their icon.
- Closing a tab that isn't pinned removes it from the list.
- The address lives in the sidebar. There is no top bar.
- With the sidebar hidden, the page fills the whole window. The pointer at the left edge slides the sidebar over the page.
- Light and dark.

**The start page (the "shelf")**
- The desktop shows through a strong blur with almost no tint. Large thin figures show the time, with the date below, a search bar and one row of site icons.
- iPhone and iPad can't show a wallpaper, so they get a still light in the color of the space. The icons stand in the middle there too, away from the bar.
- The row magnifies under the pointer like the Dock. The name appears above the icon.
- A dot marks open pins. Command-1 through Command-8 count only open tabs in sidebar order, including open pins. Command-9 chooses the last open tab.
- The genie opens a pin from the shelf and returns to the shelf with Back when the page has no earlier history.

**The command bar**
- Command-T. Words search Google, an address opens the page, and it finds open tabs, history and bookmarks. Ordinary windows can suggest multiword searches using Google. Turn them off in Settings → General.

**Features**
- Tabs: spaces, pinned tabs, auto-archive, split view, recent tab switcher, nested tabs, search inside open tabs.
- Getting around: Peek, full tabs for incoming links, link rules, custom shortcuts, two-finger back, pinch to see all tabs, page zoom.
- Reading and media: floating video, and optional dark mode for any site. It starts off because it costs speed. See <doc:Performance>.
- Page tools include a full-page screenshot, the Mac share menu and Downloads. Opening downloaded PDFs in Preview is manual by default.
- Feel: colors that follow the page, a theme for each space, full page mode, trackpad haptics.
- <doc:SyncFlow> in the provisioned Release build. It starts on, says so before the first transfer, and can be turned off.
- Safari web extensions load from the apps installed in Applications, after a review of their access. WebKit has none built in. Chromium can’t load Safari extensions, so it runs its own from the Chrome Web Store, after the same kind of review. Neither engine has an extension built in. See <doc:ExtensionsFlow>.

**Privacy**
- Plume suggests logins under the fields of an existing sign-in and offers to save new ones for each space on this Mac. Touch ID or the Mac’s password opens each one. Apple gives no public way to list a person’s Apple Passwords for any site, so Plume opens a native card where the system’s own AutoFill works. See <doc:Security>.
- Chromium in Plume has no copy protection for video and music. Google licenses its Widevine module separately, so Plume offers WebKit for a page that asks, and the person decides.
- Plume keeps its own passkeys on this Mac and uses them in both engines, because Apple’s are open only to its approved browsers. A site that accepts ML-DSA-65 gets a quantum-resistant one.
- Fingerprinting: WebKit's own protection, plus a content blocker you add, with a switch per site. No scripts that fake values.
- Site notifications only while that site's tab is open.
- Private WebKit switches are allowed for dark mode and for fingerprinting protection.

### Scope

See <doc:StartPageFlow> for the shelf transition, <doc:TabsFlow> for tab nesting and restoration, and <doc:SitePanelFlow> for appearance and privacy controls. <doc:Architecture> covers the web view and early request blocking.

Reader mode, Web Inspector, importing browser profiles and restoring recent activity on the start page are outside the current scope.

### Known limits

- Passkeys saved in Apple Passwords, on an iPhone or on a security key don’t work in Plume. Its own passkeys stay on one Mac and are lost with it, so keep another way into each account. A site that demands a certified device may refuse them.
- A site reached over plain HTTP on the public internet can’t open, even after the person agrees to one visit, because the system refuses it. Local addresses work.
- A sign-in window can’t send its result back to the page that opened it, because new windows open as independent tabs.
- Video call support depends on site requirements, permission decisions and the codecs available in each engine.
- Web push for closed sites is not available to apps like this.
- No browser can hide everything: the IP address, time zone and language stay visible to sites.

### Gesture and playback compatibility

On an unzoomed page an inward pinch begins the tab overview. On a zoomed page the gesture first changes page zoom. Lift and pinch again for the overview. Verify physical trackpad input separately from replay. Picture in Picture availability varies by page and media. The compact window in <doc:FloatingVideoFlow> uses the original browser window.

### Website sign-in

Sign in with Apple on the web uses the site’s own Services ID, domain and return URL. Plume keeps that website flow. A native authorization request for Plume would identify a different client. See Apple’s [web configuration guide](https://developer.apple.com/help/account/capabilities/configure-sign-in-with-apple-for-the-web/).

Apple's [web view guidance](https://developer.apple.com/documentation/authenticationservices/supporting-passkeys) requires an associated domain for ordinary web views. The [browser entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.web-browser.public-key-credential) for arbitrary sites requires an organization and Apple approval. Plume does not include this entitlement, so ``PagePasskeys`` acts as the passkey provider itself. Use another browser for an account whose only passkey is in Apple Passwords, and add one for Plume from the account’s settings. A session there does not automatically transfer to Plume.
