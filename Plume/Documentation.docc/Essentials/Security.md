# Security

What Plume defends, from whom, and how.

## Overview

A browser runs code written by strangers all day. WebKit already isolates each page in its own locked-down process, and Apple patches it.
Plume's job is not to weaken that, and to be careful with everything that crosses from a page into the app.

### Who might attack

1. **A hostile website**, through its address, title, icon, file names, pop-ups, dialogs, downloads and messages to the app.
2. **A bad extension**, with more access than it needs.
3. **A bad file** that was downloaded.
4. **Another app on the Mac** that tries to inject code or read Plume's data.
5. **Us**, by logging browsing data, adding a risky package, or leaving a shortcut in.

### Hardening the app

From Apple's `audit-xcode-security-settings` skill. It is written for C and C++ too. Plume is pure Swift, which already prevents most
memory bugs, so only these apply. `tools/step check` reads the entitlements from the **built Plume Debug**, not just from the project file, and `ProtectionTests`
reads each entitlement and the signed pointers from the running app. From the app's signature on disk it reads the Hardened Runtime and the complete list
of entitlements, and refuses any that isn't expected. The guard also verifies the Hardened Runtime and the signed entitlements of both Apple silicon slices of Plume Release and Lab Release.
<doc:xcode-security-settings> records every decision and what the protections cost.

| Protection | Setting or entitlement |
|---|---|
| Enhanced Security, every target | `ENABLE_ENHANCED_SECURITY = YES` in the project's `.xcconfig` |
| Signed pointers (arm64e) | `ENABLE_POINTER_AUTHENTICATION = YES` and explicit `ARCHS = arm64 arm64e` |
| Runtime protections | `com.apple.security.hardened-process`, `.enhanced-security-version-string` = `2` |
| Hardened heap, read-only system state, library and message limits | `.hardened-heap`, `.dyld-ro`, `.platform-restrictions-string` = `2` |
| App Sandbox | `com.apple.security.app-sandbox` |
| Hardened Runtime | `ENABLE_HARDENED_RUNTIME = YES` |

The two that end in `-string` need macOS 26.4. Their older forms, with the same names without `-string`, cover 26.0 to 26.3.

**Later, not now: hardware memory tagging.** It needs a Mac with an M5 or newer, and the owner's current Mac is older, so it can't be tested.
When the Mac changes: turn on soft mode, read the simulated crash reports, then enforce it.
**Doesn't apply:** checked pointer arithmetic (not for Macs) and the C and C++ warnings, as long as Plume has no C code.

Never add `disable-library-validation`, `allow-unsigned-executable-memory`, `allow-dyld-environment-variables`, JIT or a temporary
sandbox exception. If something seems to need one, that is the owner's decision, with the reason in plain words.

### Rules for what comes from a page

- **Addresses:** open only `https` and `http` (upgraded where possible), plus `about:blank` and `blob:` where WebKit needs them. `file:`,
  `javascript:` and `data:` never open at the top level from a page. Other schemes ask first, naming the app that would open.
- **The address shown is the truth:** it comes from WebKit's committed address, never from the page's title or the address still loading.
  Show the real domain clearly. Show look-alike international names in their encoded form.
- **Text from a page** (titles, dialogs, file names) is data: shortened, without control or direction-changing characters, and never
  shown so that it could pass for Plume's own interface. Dialogs always name the site.
- **Tab captions and pictures** are decorative. Plume strips control characters, line breaks and directional overrides from the first 160 Unicode scalars. It never fetches a separate icon. An isolated main-frame check looks only for an inline PNG among the first 64 head children. Navigation invalidates outstanding reads. The decoder accepts at most 64 KiB of Base64 and one PNG frame up to 512 pixels on each side. The thumbnail is capped at 54 pixels and decoded off the main actor. Other sites get a local symbol or initial. Neither the icon nor the caption enters saved tab metadata. Ordinary history has separate rules.
- **Permissions** name the site, are asked once per site, are off for insecure pages and can be seen and removed in one place.
- **Downloads** start only from a person's click or after asking, keep the quarantine flag, can't choose a path, and never open themselves.
  The only automatic opening is a clicked PDF after completion, a header check and quarantine readback. See <doc:DownloadsFlow>.
- **What a script of ours reads in a page** is still the page's word. Running it in its own `WKContentWorld` stops the page from replacing the script's functions and
  variables, but the elements are shared, and a page can also clear its list of loaded resources. Tried in step 1.1: a hostile page made an extension look present that
  wasn't loaded. So no protection is shown as on, and nothing is allowed, because of something read in a page. Ask WebKit instead.
- **Messages from pages to the app** are avoided. The only planned one is for notifications. It runs in its own `WKContentWorld`, accepts
  one small fixed shape, checks the frame's real origin, and is rate limited.
- **Certificate errors** are never bypassed. There is no "continue anyway".
- **Fraud warnings** (`isFraudulentWebsiteWarningEnabled`) stay on.

### Rules for extensions

- An extension loads only from the app it came with. WebKit then refuses files that don't match the bundle's signature, which a plain folder doesn't have. Changed
  copies were tried: with a changed manifest or no signature, the extension isn't created. With a changed background script it seems to load, nothing throws, and only the
  context's `errors` say so. So Plume reads `errors` after loading, and treats an extension with one as not protecting.
- The signature shows a changed file, not who made the extension: another app in the same place, with a signature of its own, would still load. Step 5.1 has to check the maker too.
- It gets what its manifest requires and nothing else. Optional permissions are refused until the owner says yes. An update that wants more asks again.
- It never reaches private windows unless the owner allows it.
- A request to open a tab or window goes through Plume, which can refuse it.
- WebKit passes an extension's messages for a native app to the app it came with, unless Plume answers them itself. Neither of the owner's two extensions asks for that
  permission (`nativeMessaging`). One that does needs the owner's yes, like any other permission.
- Its address has a random host, new at every launch and different in every space. Pages can read it, so one that stays the same would track the owner. Deleting a
  site's data has to renew it too.
- uBlock's strict blocking, a warning before a known bad site opens, stays off, as in Safari. `isFraudulentWebsiteWarningEnabled` still warns about fraud.
- Until its lists work, after launch, a page isn't protected by it. Plume never shows protection as on before it is.

### Rules for our own code

- The code is public, so assume attackers have read it. See <doc:Repository>.
- Strict memory safety is on. Every `unsafe` needs a reason the reviewer accepts.
- Anything read from disk, iCloud, a link from another app or an old version is checked like a website's data: size, type and range.
- No passwords are stored or handled by Plume. Any other secret goes in the Keychain.
- No address, title or content in logs, crash notes or file names. Use `Logger` with private values.
- No outside packages without the owner's yes.
- Pictures used for the genie and the overview can show private pages. Keep them in the sandbox, skip private windows, and delete them
  with the site's data. An unfinished page gets no picture.
- A picture is only a picture: while one covers the page, clicks go nowhere, so nobody clicks on something they can't see. It leaves after a time limit, whatever the page does.
- A page never stands in for another site, not even for a moment. Trying the genie with one web view for every site showed how it happens: when a page never finished loading,
  the last site's page was uncovered under the new site's name. So the old page goes first, and only the load that was asked for counts as finished.
- Toggling the sidebar keeps the same live document. It takes no picture, evaluates no script and creates no second copy of the page. Native decisions still shield the page from input.
- macOS takes pictures too: AppKit saves one of each window, to restore it at the next launch. A private window turns that off, with
  `restorationBehavior(_:)` in SwiftUI or `isRestorable` in AppKit, and a test proves it.
- A private switch that disappears turns its feature off and tells the owner. It never crashes and never lowers protection silently.
  Changing fingerprinting protection preserves existing network rules such as HTTPS-only.
  If a failed policy write leaves the previous protection unverified, the engine must abandon navigation with those preferences.

### Tab data

Plume encrypts ordinary library records, search indexes, pictures, saved window contents and new offline backups before they reach storage. CryptoKit supplies fresh nonces. The additional authenticated data identifies the key, purpose and, for each library field, the space, collection and position. This limits disclosure from copied files. It cannot prevent deletion, rollback or access through an unlocked running app. Old files and freed pages may contain plaintext. Keep backups private.

The local Mac Keychain protects the random key under a separate random account name. This build has no provisioned access group for the data protection Keychain. The app uses the default macOS SecItem implementation without synchronization and holds the verified key in the storage actor for its lifetime. Losing the item can make existing data and backups inaccessible. Removing records does not update previously exported files. Restore accepts only bounded local files into empty storage and assigns fresh profile identifiers. No cookies or device grants are included. See <doc:LibraryFlow>.

Only ordinary tabs can save destinations, including paths, queries and fragments. These can be sensitive. The local SwiftData store has cloud sync disabled. The scene holds a window identifier. Defaults also hold the initial Release website profile identifier. A minus sign marks an identifier awaiting deletion so a failed write can be retried at launch. Closing a tab removes its entry unless pinned. Removing an entry is a logical deletion and does not guarantee secure erasure of database pages.

WebKit interaction state may contain form data. It stays in memory along with any temporary picture. Sleep and navigation share a check that asks an isolated script only whether editing may be possible. On macOS 27 the script can detect closed shadow roots. It stops at the host and reads no field values. A failed check or more than 50,000 elements blocks sleep and requires consent to leave. On macOS 26 websites stay awake. The navigation check treats custom elements and common empty containers as possible closed components, but cannot detect all closed roots. A separate script reads only finite, bounded scroll coordinates and restores them in the same tab on an exact URL match. Private sessions have no tab store and skip snapshots. See <doc:TabsFlow>.

### Navigation checks

``SidebarOrigin`` compares the committed scheme, authority including port, and trust. A title, path or typed address cannot supply the site shown over a full-width document. Requests keep the verified identity visible and suppress edge reveals and the sidebar toggle. A website cannot supply the controls, symbols or glass treatment.


``WebAddress`` limits both submitted and encoded addresses to 8192 bytes. It rejects credentials, ambiguous numeric hosts and invalid ports. International domain names appear as ASCII. The left edge of a long host truncates first to keep the suffix visible.

Device prompts live in native controls. The app has camera, audio input and location entitlements. A trusted site needs an explicit choice in its space before a grant. Covering the window with the script quit warning revokes active capture and blocks new grants until the warning closes. Location requires a trusted main frame on macOS 27 or newer. The legacy callback in `PrivateWebKit.swift` only denies. Expiry and reset release documents granted access, even in other tabs. See <doc:SitePanelFlow>.

Plume declines external app requests and cancels new windows. A trusted top-level site can offer one checked HTTPS GET destination. The person must allow the site in this tab and click Open tab. No opener, request body, window features or custom headers transfer. See <doc:BrowserFlow>. It allows HTTPS navigations and restricts main-frame `about:blank` to initial loading, history and local reloads. Embedded frames may use `about:blank`. The HTTPS preference requests an error on failure. WebKit can ignore that preference, so the delegate checks schemes independently.

For uploads, ``WebKitPage`` matches the requesting view, top frame, HTTPS authority and current URL. ``PageNavigation`` accepts one selection at a time. Navigation cancels the task before redirects. The reply rechecks the active window, document, site and trust. A return to the same URL cannot revive a cancelled selection. ``UploadPicker`` asks the system for files with aliases unresolved. It checks fresh file metadata off the main actor and declines the whole batch on failure. Plume passes the original selection to WebKit, releases its sandbox access on every result and keeps no bookmark, copy or list of paths. WebKit manages files already shared with the page. Cancelling later cannot retract data the website has received.

``PageLocation`` changes sites on main-frame commit. A page loses the warning only for HTTPS with server trust present and all content secure. WebKit handles certificate validation. Plume grants no certificate exceptions. A recovery screen hides the document from input and cancels pending site questions. A failed committed document cannot be revealed through the return action. A secure connection does not establish a site's honesty.

### The page configuration

``WebKitPage`` makes a fresh configuration on demand. On macOS its choices are:

- Ordinary Release pages share cookies, caches and other stored data within their space. Sites may recognize you after quitting. Each private session has a distinct in-memory store. Debug browsing also uses memory. See <doc:SpacesFlow>. The default user content controller has no scripts, rules or message handlers. There is no extension controller or custom scheme handler.
- Fraud warnings, automatic HTTPS upgrades for known hosts and the system Screen Time blocking view stay enabled. App-bound domains are off because this is a browser. The navigation delegate restricts the offline document more tightly.
- Automatic popup windows remain off. Content JavaScript starts disabled in the configuration. Only a validated ordinary HTTPS main-frame action with available rules can enable it. A mismatched final response is cancelled before display. Private browsing and the built-in article keep scripts off. See <doc:SitePanelFlow>. Inspection stays off. The remaining preferences use WebKit's defaults for rendering and accessibility.
- All media playback requires a gesture. Plume can enlarge a playing main-frame video from its own controls. Website element full screen is enabled only for views created with a native notice provider. WebKit checks user activation. Plume matches the web view to the active window and its URL to the committed HTTPS document. Native controls identify the top page, wrap the ASCII host without inserting visible hyphens, and provide an exit above the website. During presentation Plume declines new site questions and file requests. See <doc:BrowserFlow>. AirPlay is off for all pages. Inline playback, Picture in Picture, selection granularity, data detectors and viewport scaling switches are unavailable on macOS.
- Incremental rendering stays enabled so WebKit can lay out the document normally. The native host covers the first load. Content sets its own direction. Inline predictions stay off. Adaptive image glyph and Writing Tools behavior follow system defaults. The sample has no editable fields. Immersive environments are specific to visionOS.
- The user agent keeps WebKit's platform and engine tokens. The application suffix uses the system major version and a Safari compatibility token. It omits Plume's name and build number. It makes no claim about which Safari update is installed.
- WebKit owns process reuse. No deprecated process pool, media or selection overrides are set.
