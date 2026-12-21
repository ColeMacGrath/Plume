# Security

What Plume defends, from whom, and how.

## Overview

### Local MCP and dependency trust

``AssistantAccess`` defaults to off. The local preference contains a fresh generation for each opt-in. It is a revocation marker, never a credential. The window observes changes and checks the launch generation before acting and after waiting for approval. Enabling applies to all local callers that can launch this executable. The first navigation requires a native decision. The person can authorize automatic visits, status, reads, viewport actions and engine changes in this visible temporary session. Restoring manual review, changing client family, ending the connection or disabling access revokes automation. A client name is self-reported. The pipe owner can impersonate a name or forward results. No user name, process ID or tool annotation authorizes a request. Copying setup shares the executable path with the pasteboard.

Only `--mcp` serves local plaintext standard streams. The server uses Apple frameworks, caps each incoming line at 32 KiB, permits one outstanding action and accepts only known arguments. No external listener, resumable requests, arbitrary evaluation, simulated input, form filling, screenshots or ordinary tab reads. A process shares Plume’s sandbox and privileges. Temporary WebKit and Chromium storage stays separate from ordinary browsing. Hidden or unverified pages cannot supply automatic content. The assistant rechecks identity after waiting. Only an isolated, fixed WebKit program reads visible main-frame prose or moves the viewport. No field values or raw markup leave it. This filtering cannot detect every secret, harmful instruction or sensitive route.

Site scripts default off. Native approval can reload one exact HTTPS authority in WebKit. Only the local checkbox on the first visit or a script request can authorize all eligible WebKit main documents for this session. Tool arguments cannot grant access. Check each destination and reject a response if its grant differs. The in-memory session choice survives a return to manual review or a switch back from Chromium. Ending the session clears it. A tool call from a different reported client family ends a session with this grant. This permits network requests, including third-party resources. Chromium pins one script-free main document to the approved URL, blocks subframes, redirects and downloads, and uses the existing private proxy path. Named-site validation rejects literal IPs, local suffixes, credentials and explicit ports. DNS and subresources can still reach other hosts. The encrypted global proxy policy and kill switch govern Release. A changed policy ends the session. Debug uses an in-memory controller.

An ordinary change passes through ``AssistantProposal``. A short-lived encrypted preference binds the proposal to the grant, live server PID, unique ID and deadline. The ordinary app authenticates and revalidates it, displays the fields in a native sheet and checks the current space and directory again at confirmation. Only that app writes through its existing services. The reply contains the request ID and outcome alone. Timeout, cancellation or disconnect clears pending data. An abandoned ciphertext may remain after a crash but expires in a minute. Never authorize a proposal from its receipt. No proxy credentials, routing activation, space deletion or replacement of existing link rules. Ordinary sync rules still apply.

MCP has no package dependency. Reject new Swift package declarations and checkouts. Keep the separate Chromium source, signing, runtime and update checks intact.

### Page and file boundaries

Autoplay requires an exact HTTPS top-level grant, a successful authenticated settings read and a verified signed WebKit setter and getter. The initial configuration sets the explicit deny policy before creating the web view and still requires a gesture for media playback. Reject a response that would carry an exception to another authority. Revocation immediately removes the saved choice in memory and asks live pages sharing that rule to restore the WebKit gesture requirement. The checked live update reuses the exact committed navigation preferences, including script and fingerprint protections, and refuses a suspended or closed view. No page is reloaded, and previously started playback is left under WebKit’s control. If the live switch is unavailable, an explicit reload can apply the new rule. Cached history with a changed permission cannot resume. Weakly keyed WebKit history entries keep their granting preferences available to revoke again after Instant Back, without retaining removed history items. Older builds and backups cannot introduce grants. A private window keeps its own rules.

Each local HTML tab uses a separate nonpersistent store. Its file and optional folder access end on tab or window close. The main page is confined to a regular HTML document. Only the user can widen file read access by choosing its containing folder. Local scripts can use HTTPS, so treat the folder's contents as available to the page. Local documents never enter ordinary history or extension contexts.

A browser runs code written by strangers all day. WebKit already isolates each page in its own locked-down process, and Apple patches it.
Plume's job is not to weaken that, and to be careful with everything that crosses from a page into the app.

### New tabs

The start page reads local pins without contacting sites. A pin opens its original tab by identity. Its title and thumbnail cannot supply a destination. Only an explicit ordinary HTTPS pin retains a short, single-line label in the encrypted local tab record. Filter control characters on save and restore. Backup exports and iCloud omit these labels. Reject input that resembles a broken scheme with doubled slashes before it can become a search. The field sends nothing until Return. See <doc:StartPageFlow>.

All Tabs, Control-Tab and sidebar hover may show a small image of an ordinary HTTPS page, including one with JavaScript. WebKit must have trust evidence and secure content. On macOS 27 the grid, switcher and sidebar hover can inspect open and closed shadow components and readable same-origin HTML frames in an isolated world. The stricter sleep-picture check stops at any shadow host or frame. It checks descendants to depth 12 with one shared element budget, without reading field values. Temporary cards may ignore a frame with hidden visibility, no layout box or zero width and height in both layout and rendering. A transparent frame or one made visible despite a hidden attribute still needs inspection. Rendered sandboxed or unreadable frames and sensitive controls prevent capture. An untouched native text field or text area can qualify when it has no layout box, shows an empty placeholder or is marked for search by its role, query name or enclosing form. Check the host for sensitive hints before skipping WebKit’s own editable internals. Continue checking author components, including closed roots. Unknown results, more than 12,000 elements and WebKit on macOS 26 all produce a fallback tile. The edit and click observers have no access to closed roots. A website’s sleep picture follows the same checks because the grid can reuse it. Plume’s bundled offline article has no network origin. Each request checks the document, capture state, edits and detectable sensitive controls before and after the snapshot. Live cards allow inline playback, ordinary checkboxes, radio buttons, sliders, selectors and empty comment boxes. A readable unsandboxed blank frame still requires the same recursive inspection. Sleep pictures additionally require inactive playback and the stricter control checks. A hidden or search field with a username, passkey, password, one-time code or card autofill hint also rules out a picture. The check matches hint tokens even after section or billing qualifiers. It never reads the field value. Dedicated sign-in and private windows, extension settings, pages with rendered unreadable frames and pages with active capture are excluded. Common sign-in and payment addresses also fall back to a tile. Custom interfaces can still display account information. These pictures live only in the visible interface. Plume drops them on a document change or dismissal and never writes them to its data store.

A shelf transition can use only a picture eligible for the same window, from a waking browser or a guarded return. The browser drops the picture at the end of motion. Tab changes, a new site identity and a native decision interrupt picture display. Nothing is written to a preview file by the app.

### Suggestion boundary

Find uses only the current document. It does not use the suggestion service or copy its phrase to the clipboard. Explicit page zoom preferences use profile-scoped site digests. These are guessable, distinct from history and reset separately. See <doc:BrowserFlow>.

Only <doc:CommandBarFlow> requests suggestions. The request contains a fixed output format and the eligible edited phrase. A single word may be an unfinished host and stays local. A suggestion can only create a search. Tab identity and verified hosts come from the window, independent of suggestion text.

### Who might attack

1. **A hostile website**, through its address, title, icon, file names, pop-ups, dialogs, downloads and messages to the app.
2. **A bad extension**, with more access than it needs.
3. **A bad file** that was downloaded.
4. **Another app on the Mac** that tries to inject code or read Plume's data.
5. **Us**, by logging browsing data, adding a risky package, or leaving a shortcut in.

### Hardening the app

From Apple's `audit-xcode-security-settings` skill. It is written for C and C++ too. Plume is pure Swift, which already prevents most
memory bugs, so only these apply. `AgentTools/plume check` inspects staged protection settings. Run `ProtectionTests` to inspect the signed Debug app, including sandbox restrictions, Hardened Runtime, expected entitlements and signed pointers. Sensitive paths add this suite automatically. For signing or distribution changes verify both signed Apple silicon slices separately. Never infer Release entitlements from Debug results.
<doc:xcode-security-settings> records every decision and what the protections cost.

For daily use, verify the signed executable on both Apple silicon slices. A development build can carry `com.apple.security.get-task-allow` even in Release. Follow [Apple’s distribution guidance](https://developer.apple.com/documentation/security/resolving-common-notarization-issues) and exclude this entitlement from the final signature. For a local daily build only, pass `CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO` to `xcodebuild` and compare the other entitlements with the expected set. Keep development builds separate for debugging and Instruments.

| Protection | Setting or entitlement |
|---|---|
| Enhanced Security, every target | `ENABLE_ENHANCED_SECURITY = YES` in the project's `.xcconfig` |
| Signed pointers (arm64e) | `ENABLE_POINTER_AUTHENTICATION = YES` and explicit `ARCHS = arm64 arm64e` |
| Runtime protections | `com.apple.security.hardened-process`, `.enhanced-security-version-string` = `2` |
| Hardened heap, read-only system state, library and message limits | `.hardened-heap`, `.dyld-ro`, `.platform-restrictions-string` = `2` |
| App Sandbox | `com.apple.security.app-sandbox` |
| Hardened Runtime | `ENABLE_HARDENED_RUNTIME = YES` |

The two that end in `-string` need macOS 26.4. Their older forms, with the same names without `-string`, cover 26.0 to 26.3.

Hardware memory tagging remains deferred pending testing on compatible hardware. Review compiler hardening separately for the Swift host, the C++ wrapper and the Objective-C++ Chromium bridge. See <doc:xcode-security-settings>.

Keep library validation enabled. Do not introduce unsigned executable memory, dynamic loader environment overrides, new JIT access or temporary sandbox exceptions. Any exception requires explicit maintainer approval and a documented justification. The existing Chromium JIT boundary is described in <doc:xcode-security-settings>.

### Rules for what comes from a page

- **Addresses:** open only `https` and `http` (upgraded where possible), plus `about:blank` and `blob:` where WebKit needs them. `file:`,
  `javascript:` and `data:` never open at the top level from a page. Other schemes ask first, naming the app that would open.
- **The address shown is the truth:** it comes from WebKit's committed address, never from the page's title or the address still loading.
  Show the real domain clearly. Show look-alike international names in their encoded form.
- **Text from a page** (titles, dialogs, file names) is data: shortened, without control or direction-changing characters, and never
  shown so that it could pass for Plume's own interface. Dialogs always name the site.
- **Tab captions and pictures** are decorative. Plume strips control characters, line breaks and directional overrides from the first 160 Unicode scalars. An isolated main-frame check prefers an inline PNG among the first 64 head children. An ordinary secure page with scripts allowed may make one credential-free request for a PNG or ICO at the same origin. A same-origin PNG touch icon is a fallback before the root favicon. It sends no referrer, follows no redirect and uses no lookup service. Sign-in, private windows, previews and simulated pages never initiate this request. The isolated check receives only the expected origin, never the page path or query. Known sign-in and payment routes skip lookup. Before using a cached icon or starting a request, Plume checks the main document for password fields and credential or payment autocomplete hints without reading their values. It repeats the check before accepting fetched bytes. This heuristic cannot identify every custom, embedded or late form. The site may observe the extra request. Navigation invalidates stale results. The decoder accepts at most 48 KiB of bytes, up to eight icon representations or one PNG frame, with each dimension at most 512 pixels. It produces a thumbnail up to 54 pixels off the main actor.

  Each ordinary space may reuse up to 64 fresh thumbnails in memory, matching the authority and icon path. Reuse ends after at most fifteen minutes. Site data removal retires that collection. A separate automatic pin image belongs to the saved pin. Only a reusable site image can be redrawn as a bounded PNG for the authenticated window record. No source file, icon URL, page title or screenshot goes into the pin image. The local window budget is 512 KiB, at most 4 KiB per pin. Removing a pin removes its saved image. Backups omit icons.

  On ordinary HTTPS pins, Edit Pin accepts an explicit name and a user-selected image. Scoped file access ends after bounded import. A single PNG, JPEG or HEIC up to 8 MiB and 24 million pixels is drawn into a cleared 32 by 32 sRGB bitmap. Each custom image adds exactly 4096 raw bytes before encoding. Only that fixed size is accepted from local or synced data. Original paths and metadata are discarded. Custom labels and pixels are display hints, never origin evidence. The encrypted local session keeps them. Eligible pins can also carry them in the opt-in encrypted iCloud collection. Manual backups omit both. Ordinary history has separate rules.
- **Permissions** name the site, are asked once per site, are off for insecure pages and can be seen and removed in one place.
- **Downloads** start only from a person's click or after asking, keep the quarantine flag, and never open themselves. A website can't choose a path. Only the person chooses the folder, in Settings or a save panel, and only a verified file leaves the app's staging folder.
  The only automatic opening is a clicked PDF after completion, a header check and quarantine readback. An explicit download needs no second file-type prompt. Unrecognized formats and suspected programs or scripts never open automatically. Cancel removes only the incomplete file at the app-selected destination after the writer stops. Saved file actions check the path and quarantine again. Only an explicit drag can export a copy. Download references are stored separately from browsing history. Forgetting an entry removes the authenticated reference without deleting its file. A fresh download requires an explicit action and the original live tab. WebKit rebuilds the checked GET without copying request headers. Chromium consumes a page-local grant identified by the previous transfer ID. The service accepts no replacement URL from the app for this action. It rechecks proxy policy and requires the original and final URLs to match. No request URLs or resume tokens are added to receipts. See <doc:DownloadsFlow>.
- A generated download belongs to the active verified HTTPS document. A same-origin blob or form response may need a one-use native decision. Decline stale decisions, prevent automatic opening and keep submitted data out of retries and receipts.
- Treat page content read in an isolated `WKContentWorld` as untrusted. The page can still change shared elements and clear its resource list. A hostile document can imitate extension activity. Use WebKit state for protection indicators and authorization decisions.

- **Messages from pages to the app** are avoided. The only channel is for a tab’s unread count. It runs in its own `WKContentWorld`, accepts
  one small fixed shape, checks the frame's real origin, and is rate limited.
- **Certificate errors** are never bypassed. There is no "continue anyway".
- **Fraud warnings** (`isFraudulentWebsiteWarningEnabled`) stay on.

### Rules for extensions

- Load Safari extensions from the signed provider app. Verify rejection of missing signatures and altered manifests. A modified background script can cause a context error even if loading returns normally. Inspect the context’s `errors` before reporting protection.

- The signature shows a changed file, not who made the extension: another app in the same place, with a signature of its own, would still load. Plume checks the developer team and both identifiers in the signed code. See <doc:ExtensionsFlow>. Opening or selecting an extension settings tab rechecks the signed identity and uses the loaded provider’s own configuration. Its navigation and response must belong to that same extension in the same space. An ordinary site cannot supply an options page. A matching visible extension popup can request its exact declared options URL with a bounded fragment, through either options or tab-creation APIs. The originating ordinary document and window are checked again before presentation. Other URLs are refused.
- It gets what its manifest requires and nothing else. Optional permissions require explicit user consent. An update that wants more asks again.
- It never reaches private windows unless the user allows it.
- A request to open a tab or window goes through Plume, which can refuse it.
- WebKit passes an extension's messages for a native app to the app it came with, unless Plume answers them itself. Plume rejects native messaging in both the permission review and the message callbacks.
- Its address has a random host, new at every launch and different in every space. Pages can read it, so one that stays the same could link visits across sessions. Deleting a
  site's data has to renew it too.
- uBlock's strict blocking, a warning before a known bad site opens, stays off, as in Safari. `isFraudulentWebsiteWarningEnabled` still warns about fraud.
- Until its lists work, after launch, a page isn't protected by it. Plume never shows protection as on before it is.

### Rules for our own code

- The code is public, so assume attackers have read it. See <doc:Repository>.
- Strict memory safety is on. Every `unsafe` needs a reason the reviewer accepts.
- Anything read from disk, iCloud, a link from another app or an old version is checked like a website's data: size, type and range.
- No passwords are stored or handled by Plume. Any other secret goes in the Keychain.
- No address, title or content in logs, crash notes or file names. Use `Logger` with private values.
- Shift-click previews require a main-frame link on an active verified site. Reject embedded senders, downloads, form bodies, credentials and unsupported destinations. The isolated preview cannot grant devices, present website windows, or start a file transfer. Keep only a freshly validated HTTPS address. See <doc:PeekFlow>.
- No outside packages without explicit maintainer approval.
- Pictures used for the genie and the overview can show private pages. Keep them in the sandbox, skip private windows, and delete them
  with the site's data. An unfinished page gets no picture.
- Chromium loads a digest-checked, isolated script on ordinary HTTPS documents. It tracks edits without reading field values, sending requests or storing data. The engine checks the isolated world of the current main frame before and after a bounded capture using local DevTools commands. No debugging port is opened. Discard the result if the document, revision, request or eligibility changes. The app holds the picture in memory only for the temporary preview.
- Tab overview uses the temporary picture rules above. Sleep still refuses pages running website scripts. Private cards drop the address, title, icon and picture. A native decision cancels the grid. Only a direct selection can activate another page.
- A picture is only a picture: while one covers the page, clicks go nowhere, so nobody clicks on something they can't see. It leaves after a time limit, whatever the page does.
- Remove the previous page before presenting a new site identity. Accept completion only for the requested navigation. Test a stalled load to ensure a transition cannot reveal content from the previous site under the new address.

- A split uses only tabs already belonging to this window. Reject a third member, a provider settings tab or a tab already assigned to another group. Check the selection and drop bounds again at release. Only the active pane owns input and the address. When focus moves between panes, dismiss pending requests, resign web content focus and revoke device and location access. Refuse new downloads and full-screen requests on the inactive pane. Keep the active site visible beside native decisions.
- Toggling the sidebar keeps the same live document. It takes no picture, evaluates no script and creates no second copy of the page. Native decisions still shield the page from input.
- macOS takes pictures too: AppKit saves one of each window, to restore it at the next launch. A private window turns that off, with
  `restorationBehavior(_:)` in SwiftUI or `isRestorable` in AppKit, and a test proves it.
- A private switch that disappears turns its feature off and alerts the user. It never crashes and never lowers protection silently.
  Changing fingerprinting protection preserves existing network rules such as HTTPS-only.
  If a failed policy write leaves the previous protection unverified, the engine must abandon navigation with those preferences.

### Tab data

Plume encrypts ordinary profile names, colors, script blocks, saved location grants, link rules, download receipts, library records, search indexes, pictures, saved window contents and new offline backups before they reach storage. CryptoKit supplies fresh nonces. The additional authenticated data identifies the key, purpose and, for each library field, the space, collection and position. This limits disclosure from copied files. It cannot prevent deletion, rollback or access through an unlocked running app. Old files and freed pages may contain plaintext. Keep backups private.

History deletion and WebKit record removal are separate decisions. The second requires the displayed group to match the host at a domain boundary. Neither option removes backups. Bookmark folders are encrypted alongside their entries. Explicit bookmarks preserve the URL you choose.

The local Mac Keychain protects the random key under a separate random account name. This build has no provisioned access group for the data protection Keychain. The app uses the default macOS SecItem implementation without synchronization and holds the verified key in the storage actor for its lifetime. Losing the item can make existing data and backups inaccessible. Removing records does not update previously exported files. Restore accepts only bounded local files into empty storage and assigns fresh profile identifiers. No cookies or device grants are included. See <doc:LibraryFlow>.

Only ordinary tabs can save destinations, including paths, queries and fragments. These can be sensitive. The local SwiftData store has cloud sync disabled. The scene holds a window identifier. Defaults also hold the initial Release website profile identifier. A minus sign marks an identifier awaiting deletion so a failed write can be retried at launch. Closing a tab removes its entry unless pinned. Removing an entry is a logical deletion and does not guarantee secure erasure of database pages.

WebKit interaction state may contain form data. It stays in memory along with any temporary picture. Before sleep, an isolated script checks whether editing may be possible. On macOS 27 it detects closed shadow roots and stops at the host. A failed check or more than 50,000 elements blocks sleep. Websites stay awake on macOS 26. Sign-in navigation retains this conservative scan with a best-effort check for closed components on macOS 26.

For ordinary and private browsing, ``PageEdits`` installs isolated listeners at document start. A trusted input or change event sets a temporary flag. In the main frame, credential edits in one native form keep the listeners active until an ordinary edit or edit in a second form makes the warning unconditional. A trusted native submit-button click or Return followed by a trusted submit event in that form can authorize one scripted HTTPS advance within three seconds on the focused HTTPS page. An email field alone needs an explicit sign-in path. The existing account challenge also recognizes specific non-form verification controls on the exact trusted origin. Field types and autocomplete hints identify credentials without inspecting their contents. Ordinary fields, controls outside the form and expired actions cannot use this permission. The edit flag remains set for previews and later navigation. Media controls and range adjustments are excluded. A child frame can signal only that an edit occurred, including after a cached restoration. Plume checks the sending view, controller, frame and isolated world. A new main document resets the child flag. A failed main-document check requires a leave decision. No field values or keystrokes are read or saved. These flags do not authorize sleep.

A separate script reads only finite, bounded scroll coordinates and restores them in the same tab on an exact URL match. Private sessions have no tab store and skip snapshots. See <doc:TabsFlow>.

### Navigation checks

``SidebarOrigin`` compares the committed scheme, authority including port, and trust. A title, path or typed address cannot supply the site shown over a full-width document. Requests keep the verified identity visible and suppress edge reveals and the sidebar toggle. A website cannot supply the controls, symbols or glass treatment.


``WebAddress`` limits both submitted and encoded addresses to 8192 bytes. It rejects credentials, ambiguous numeric hosts and invalid ports. International domain names appear as ASCII. The left edge of a long host truncates first to keep the suffix visible.

Device prompts live in native controls. The app has camera, audio input and location entitlements. A trusted site needs an explicit choice in its space before a grant. Covering the window with the script quit warning revokes active capture and blocks new grants until the warning closes. Location requires a trusted main frame on macOS 27 or newer. The legacy callback in `PrivateWebKit.swift` only denies. Expiry and reset release documents granted access, even in other tabs. See <doc:SitePanelFlow>.

A page can ask to open another app through a custom scheme only after a native question that names the verified site, the app and its signing team. Plume excludes web, file, script, network share, terminal and automation schemes, requires a signature from Apple's chain, rechecks the document and handler after consent and opens the exact link only with that app. Embedded frames, previews and sign-in windows cannot ask. See <doc:BrowserFlow>. The stricter incoming authorization return below keeps its own rules.

Plume handles an incoming HTTPS code authorization transaction in the same live ordinary tab as follows. The original app link must specify the code response type, exactly one restricted custom authorization endpoint and a bounded state. The visible, verified, committed main-frame authority must match the initiating authority. A provisional server redirect gives insufficient evidence of the redirect issuer, so Plume cancels it rather than accepting the earlier committed authority after the fact. The return must carry exactly one code and the same state, without user information, fragments, bodies, extra query parameters or path substitution. Handoff and ordinary browser destinations establish no transaction. The handler must be the only registered application, a verified Developer ID-signed bundle directly in Applications declaring the exact scheme. A native question identifies the site and handler without displaying callback values. The transaction is consumed before the question, expires after ten minutes and ends on a native navigation command or release of its page. Plume rechecks the document, selection, handler identity and expiry after consent before requesting an explicit open. No callback is written to browser history, passed as command-line arguments or launched in Debug. Plume cancels new windows. A trusted top-level site can offer one checked HTTPS GET destination. The person must allow the site in this tab and click Open tab. No opener, request body, window features or custom headers transfer. See <doc:BrowserFlow>. It allows HTTPS navigations and restricts main-frame `about:blank` to initial loading, history and local reloads. Embedded frames may use `about:blank`. The HTTPS preference requests an error on failure. WebKit can ignore that preference, so the delegate checks schemes independently.

The Plume sandbox allows printing and read-write access to user-selected files. This grants the app write access even when a picker was opened for an upload. The upload path reads only. Direct PDF export requires a distinct save panel, a PDF extension, the original document and window, and a location chosen by the person. Plume releases that access on completion. The printed or exported document can contain personal information. Private windows do not offer these commands.

For uploads, ``WebKitPage`` matches the requesting view, top frame, HTTPS authority and current URL. ``PageNavigation`` accepts one selection at a time. Navigation cancels the task before redirects. The reply rechecks the active window, document, site and trust. A return to the same URL cannot revive a cancelled selection. ``UploadPicker`` asks the system for files with aliases unresolved. It checks fresh file metadata off the main actor and declines the whole batch on failure. Plume passes the original selection to WebKit, releases its sandbox access on every result and keeps no bookmark, copy or list of paths. WebKit manages files already shared with the page. Cancelling later cannot retract data the website has received.

``PageLocation`` changes sites on main-frame commit. A page loses the warning only for HTTPS with server trust present and all content secure. WebKit handles certificate validation. Plume grants no certificate exceptions. A recovery screen hides the document from input and cancels pending site questions. A failed committed document cannot be revealed through the return action. A secure connection does not establish a site's honesty.

### The page configuration

``WebKitPage`` makes a fresh configuration on demand. On macOS its choices are:

- Ordinary Release pages share cookies, caches and other stored data within their space. Sites may recognize you after quitting. Each private session has a distinct in-memory store. Debug browsing also uses memory. See <doc:SpacesFlow>. Remote pages require the starter list before navigation. Only ordinary profile documents receive that space’s extension controller. Private pages and sign-in windows have none.
- Fraud warnings, automatic HTTPS upgrades for known hosts and the system Screen Time blocking view stay enabled. App-bound domains are off because this is a browser. The navigation delegate restricts the offline document more tightly.
- Automatic popup windows remain off. A trusted click in the focused document can start one separate HTTPS GET tab within half a second. In a frame, require an HTTPS security origin and current script approval for both sites. Consume the click in the exact source frame. An embedded advert can choose the destination of a click in that advert. Never grant the frame the main document’s other privileges. An isolated script holds a timestamp, clears it on blur or page hide and consumes it once. The page can choose an unexpected link during that interval. Recheck the selected view, document and secure source after waiting. Never attach an opener or replay a request body. Content JavaScript starts disabled in the configuration. The main document needs a validated HTTPS address and available rules. Embedded HTTPS documents can run scripts only under an already script-enabled main document and only when both site rules permit it. Plume rechecks embedded HTTPS responses when the parent runs scripts to prevent a redirect from inheriting script access. A mismatched final response is cancelled before display. Private windows have their own temporary rules. The built-in article and a missing policy keep scripts off. See <doc:SitePanelFlow>. Inspection stays off. The remaining preferences use WebKit's defaults for rendering and accessibility.
- All media playback requires a gesture. Plume can enlarge a playing main-frame video from its own controls. Website element full screen is enabled only for views created with a native notice provider. WebKit checks user activation. Plume matches the web view to the active window and its URL to the committed HTTPS document. Native controls identify the top page, wrap the ASCII host without inserting visible hyphens, and provide an exit above the website. During presentation Plume declines new site questions and file requests. See <doc:BrowserFlow>. AirPlay is off for all pages. Inline playback, Picture in Picture, selection granularity, data detectors and viewport scaling switches are unavailable on macOS.
- Incremental rendering stays enabled so WebKit can lay out the document normally. The native host reveals the first ordinary HTTPS page after a validated commit with server trust and secure content. Other first loads wait for completion. Content sets its own direction. Inline predictions stay off. Adaptive image glyph and Writing Tools behavior follow system defaults. The sample has no editable fields. Immersive environments are specific to visionOS.
- The user agent keeps WebKit's platform and engine tokens. The application suffix uses the system major version and a Safari compatibility token. It omits Plume's name and build number. It makes no claim about which Safari update is installed.
- WebKit owns process reuse. No deprecated process pool, media or selection overrides are set.

### Menus and shortcuts · 4.5

``BrowserKeys`` sends protected shortcuts to the main menu before the website. Both sidebar bindings and the PDF shortcut stay reserved even when a page has focus. A disabled command stays consumed. Preferences hold action identifiers only. Temporary windows omit closed-tab history.

### Private sessions

A private window has a dedicated nonpersistent WebKit data store and no restore identity. Its window group disables restoration and it never supplies a snapshot, persistent permissions or stored script rules. A private window has an independent download list. User-requested files and system quarantine metadata survive closure. No receipt is archived and no PDF opens automatically. See <doc:SpacesFlow>. This does not hide requests from the network or prevent a system screen capture.

### Links and identity

A link from another app is an untrusted URL, never a search or incoming sign-in callback. A checked HTTPS code authorization request can establish one restricted return in the receiving tab. The system session object owns the return channel. An ephemeral system sign-in request gets no shared store, device bridge, visits or downloads. Private browsing windows have their own download list. System sign-in windows disable restoration. See <doc:BrowserFlow>.

### Cryptography and post-quantum protection

Use post-quantum protection wherever possible. Inventory every new encryption path before coding. Identify the data, key owner, algorithm, trust boundary and minimum OS. Check [Apple’s quantum-secure workflows](https://developer.apple.com/documentation/cryptokit/enhancing-your-app-s-privacy-and-security-with-quantum-secure-workflows) against the current SDK.

- Local data and backups use CryptoKit AES-256-GCM with fresh nonces, authenticated field labels and a random Keychain key. ``StorageCipher`` rejects other key sizes, including keys from alternate providers. No public-key exchange occurs here. The existing format remains readable. [NIST’s guidance on symmetric encryption](https://csrc.nist.gov/Projects/post-quantum-cryptography/faqs) supports keeping AES-256. A lookup hash alone provides no encryption.
- If Plume needs to encrypt for another device, use the supported [CryptoKit hybrid HPKE suite](https://developer.apple.com/documentation/cryptokit/hpke/ciphersuite/xwingmlkem768x25519_sha256_aes_gcm_256) with X-Wing, which combines ML-KEM-768 and X25519. Authenticate recipients independently, bind the format and purpose, and plan rotation and recovery. Use supported quantum-secure signing for Plume-controlled signatures when needed. Avoid custom constructions and classical-only downgrades. Refuse a transfer if required protection is unavailable.
- Optional suggestions require TLS 1.3 through URLSession. [Apple’s transport guidance](https://developer.apple.com/videos/play/wwdc2025/314/) describes platform support and the server requirement. TLS 1.3 alone does not prove a quantum-secure exchange. WebKit handles website and download transport. Preserve system trust and HTTPS. Record an unknown peer negotiation as unknown.
- WebKit storage, downloaded files, system signing, Keychain internals and CloudKit service encryption have separate owners. Never promise Plume encrypts a downloaded file or controls every system algorithm. Record unsupported cases, risk and a migration plan before adopting new services. Revisit each boundary in the security audit.

### Tracking and encrypted navigation

Typed links and external web addresses drop a short list of advertising parameters. On macOS 27, an activated top-level HTTPS GET link from a trusted page can use WebKit's alternate request. On macOS 26, in-page links stay intact. Plume skips form bodies, sign-in callbacks, recognized signed or redirect parameters and ambiguous field names. The encoded path, authority, fragment and remaining query fields stay intact. Sites may still use unknown parameters for signatures.

Plume normally upgrades HTTP to HTTPS. A refused or timed-out upgrade can offer an isolated visit only for the exact submitted HTTP address, a directly entered private IPv4 address or a verified main-page HTTP link. WebKit checks the primary cause and parallel errors together. Any trust failure or more than eight errors prevents an ordinary offer. A protocol mismatch can qualify without trust evidence for directly entered private IPv4 addresses or typed localhost, 127.0.0.1 or [::1] on a custom port. Authentication challenges and redirects clear ordinary upgrade eligibility.

A typed RFC 1918 IPv4 literal with an explicit HTTP scheme can open the warning directly. No hostname lookup establishes eligibility. A bare private IP or an explicit HTTPS address still starts with HTTPS. For a typed private root with no custom port, query or fragment, an exact pre-commit HTTPS failure can show **Review HTTP visit…**. This never accepts a certificate or initiates a request. The separate warning always requires confirmation, even with a saved exception. Cancel restores the HTTPS error. Proxy blocks, client authentication, previews, app callbacks and unrelated destinations cannot authorize a visit.

A confirmed visit uses a new in-memory WebKit store with the same proxy policy and no inherited login state or extension controller. The first request must be an exact GET without credentials or a request body. Public HTTP visits allow only that request with scripts off. For a typed private IP, WebKit may run JavaScript if the site’s script policy allows it. A separate content rule list allows HTTP and unencrypted WebSocket loads on that exact IP and port. Compilation failure stops the load. Additional main-frame GETs and redirects must stay on the same IP and effective port. Authentication challenges, downloads and embedded navigations remain blocked. System HTTPS requirements still apply.

A deliberate main-frame click or explicit HTTP submission in a local tab can request a different port on the same device. A separate decision covers that exact port. A new view receives a new origin filter, checks the proxy policy again and keeps the original tab’s temporary website store. Cookies may span ports. Another IP, tab or space starts without that session. A popup cannot supply an opener, inherit a saved login from the ordinary browser or use this path to submit a form. Redirects cannot grant access to other ports.

HTTP provides no transport protection. Network observers can read and change the page, including its scripts. Never enter secrets. A saved exception covers the exact ASCII host and port in one space on this Mac. The same address may identify another device on a different network. Local encrypted space metadata holds at most 256 entries. Backup export omits them and import rejects grants. Private windows get no list.

On macOS 27, WebKit sends Global Privacy Control for top-level browsing and subresources. The signal asks sites to respect a choice and does not establish compliance. Cookie storage policy alone cannot establish cross-site tracking prevention.

### Navigation protections

``DocumentProtection`` applies the runtime-checked engine policy at the top level. A rejected write with failed rollback cancels navigation. A redirect requiring stronger settings is refused before commit. Instant Back cannot resume an older policy after a site choice or the ordinary default changes. A new, verified load in the current default generation can resume again. The engine remembers at most 64 weak history-item identities in each open page, without retaining addresses or allowing an entry from another page to supply the generation. Unavailable fingerprinting is disclosed. No script alters the website’s answers.

The extra tracking switch controls Plume’s request for WebKit’s baseline privacy flag. It is an opt-in default for ordinary HTTPS browsing in General Settings and applies independently of fingerprint protection. Private windows retain the protected default. While a verified app return is pending, Plume also keeps extra protection on and withholds tab previews. A shared ordinary preference revision invalidates previously suspended documents when changed. Turning it off can let scripts classified as trackers read form fields or use cookies and local storage on that site. Preserve policy bits already set by the system. The exception applies to a top-level HTTPS authority in one store, including embedded content governed by that document. Previews and dedicated authentication views always request the baseline. Site choices stay in memory and require a reload.

### Appearance preferences

The optional theme color carries no identity or trust. Plume accepts only opaque sRGB values, compresses the range toward the current appearance and leaves security text on independent backing. This decorative color never enters history.

Site color exceptions use the same disclosure model as site zoom. The digest includes a separate purpose and space identifier. A digest is not encryption and does not prevent guessing likely hostnames. The settings contain no page content or URL paths. Private spaces do not read or write these preferences.

### Text in open pages

The Page text mode passes a bounded phrase as an argument into a named isolated world. The fixed script returns a Boolean and never writes into the page. It skips form and editor subtrees and does not enter frames. Plume checks the document identity before showing and using a result. It keeps neither a searchable copy of the page nor a history of the query.

### Dormant links

Automatic archiving never reads a live page. It requires a sleeping tab with a known inactivity date and a query-free, fragment-free HTTPS address. The archive is part of the space's authenticated library and backup. Site and date clearing cover both history and archive blocks. See <doc:TabsFlow>.

### Incoming link rules

Only an explicit rule can send an external address to a specific space or registered application. Match the checked HTTPS authority, never a website title or URL substring. Refuse a missing space or mismatched app identity without trying another app. Application verification uses system signatures. It does not establish a network key. The local record uses the existing AES-256-GCM key with a separate purpose. See <doc:LinkRulesFlow>.

### Proxy enforcement and kill switch

``ProxyController`` enforces per-space, per-site, and global proxy routing across HTTP, HTTPS, and SOCKS5 endpoints with a hard fail-closed kill switch. ``ProxyRuleEngine`` evaluates static IPv4/IPv6 CIDRs, domains and subdomains, dot-bounded segment tokens, host globs, and URL subpaths purely locally with zero DNS lookups.

Every forced proxy configuration compiled by ``ProxyNetworkConfig`` sets `allowFailover` to `false` on `WKWebsiteDataStore.proxyConfigurations` and `URLSessionConfiguration.proxyConfigurations`. Before a WebKit navigation begins, ``WebKitProxyBridge`` checks proxy reachability, promotes dynamically matched hosts into `proxyConfigurations`, and compiles a `WKContentRuleList` blocking unseen subresources that match non-domain rules. If the required proxy is unreachable, a referenced endpoint is missing, a content rule list fails to compile, or encrypted proxy storage fails verification, traffic fails closed locally and presents ``PageFailure/proxyBlocked`` without offering an HTTP downgrade. Global rules and the manual kill switch also govern private windows, previews, system sign-in sessions, local HTML viewers, HTTP exception stores, and search suggestions.

Settings and both engines share in-flight TCP checks keyed by proxy endpoint. A change in policy cancels pending checks and invalidates any automatic retry. Only the active tab can resume an unsent HTTPS GET after endpoint preflight failed. Network failures after dispatch never trigger automatic replay. WebKit receives a new configuration when the store, policy or promoted routes change. A one-time HTTP view has a separate bridge and must pass the same proxy gate.

Proxy rules stay on the device, excluded from transferable backups and iCloud sync. AES-256-GCM authenticates the saved ``ProxyConfigurationSet`` under a separate local purpose, while optional proxy authentication credentials live exclusively in the macOS Keychain via ``KeychainProxyCredentials``.

For Chromium pages running in the team-signed `PlumeEngine` XPC process, ``ChromiumPage`` enforces the same pre-flight reachability and kill-switch gate before creating a context or starting a navigation, and pushes each space’s ``ChromiumProxyConfig`` over XPC. `PlumeEngine` holds browser creation until `OnRequestContextInitialized` has applied the base64 zero-DNS PAC script (`pac_mandatory = true`), sets `webrtc.ip_handling_policy` to `disable_non_proxied_udp`, disables `dns_over_https.mode` and `async_dns.enabled` globally while proxy enforcement is active, and runs an IO-thread fail-closed guard (`OnBeforeBrowse` and `OnBeforeResourceLoad`) that cancels requests immediately during lockout, manual kill switch, or preference failure. `--disable-chrome-login-prompt` routes 407 proxy authentication through `GetAuthCredentials` using in-memory credentials only for matching proxy hosts, never origin servers, and wipes them on update or exit.

### Unread signals

The isolated observer sends only the six-byte literal unread through a random document-specific channel. Check the controller, web view, content world, channel, main frame, HTTPS origin, current trust, active token and document identity. Reject all other messages. Treat the site's count as untrusted. It can invent activity but cannot provide the text of a Mac alert. The observer and receiver throttle events to one per 30 seconds. The space accepts one alert per site and four in total per rolling minute. Revoke before replacing the document. See <doc:SiteNotificationsFlow>.

### Encryption inventory

| Path | Protection and limits |
|---|---|
| Ordinary profiles, script blocks, tab sessions, history, archive and bookmarks | AES-256-GCM protects each payload, including search indexes and saved pictures. Structural identifiers, order and counts may remain visible. |
| Location access | AES-256-GCM binds the saved decisions to the space and installation. Old plaintext grants never authorize access. They can remain readable until replaced. A valid old ciphertext can be replayed by someone with write access. |
| Download receipts and exact link rules | Separate authenticated purposes protect locally saved records. A file deliberately saved to Downloads remains a normal file with system quarantine. |
| Proxy rules and credentials | AES-256-GCM authenticates the local ``ProxyConfigurationSet`` under its own purpose (`proxy.policy.v1`); unreadable or tampered records engage automatic fail-closed lockout. Optional proxy usernames and passwords stay in the local macOS Keychain without synchronization and never enter backups or iCloud. |
| Local MCP | No stored transcript or public-key exchange. Ordinary change proposals reuse the build’s random Keychain-backed AES-256-GCM storage key with a fresh nonce and a distinct authenticated purpose on macOS 26 or later. Debug uses isolated window test keys. No legacy format, plaintext fallback or algorithm negotiation. Fail closed on key or authentication errors. |
| Local backup | The full export uses AES-256-GCM and the original local key. Normal restore refuses plaintext. Only `--restore-legacy-backup` accepts unauthenticated version-one JSON, with all field and profile checks. No private sessions or device grants are exported. |
| Key storage | macOS manages the Keychain, device storage and platform cryptography. The database stores a random account reference. No Plume key exchange is involved. |
| Sites, extensions, transfers and suggestions | WebKit and URLSession handle TLS. The server also determines what can be negotiated. The browser does not attest to a post-quantum exchange on a given connection. |
| Extension approvals | AES-256-GCM protects mandatory permissions and sites under the local key. Each record is bound to its provider and space. An old plaintext record cannot authorize activation. The preference key reveals the provider and profile. Authentication alone cannot detect replay of an earlier valid record for the same scope and rights. |
| Settings and signatures | Zoom and color exceptions use guessable scoped hashes. System signatures verify code. Neither hashes nor signatures encrypt data. |
| Optional <doc:SyncFlow> | The private CloudKit record uses encryptedValues. Apple controls iCloud account checks, trusted devices, key distribution, rotation and recovery. Plume negotiates no device keys and makes no claim about service algorithms. Reject changed accounts and schema or revision rollback. Bind local checkpoints to the signed environment. An older untagged checkpoint still binds the account but supplies no revision or merge base. Require consent for the signed database. Never recreate a zone acknowledged in that database or treat an explicit deletion or encrypted-data reset as enrollment. Recover the original Keychain before retrying after a reset. |

A legacy plaintext profile must have no HTTP exceptions. Check all legacy profiles before creating a key or sealing any of their rules. Reject an unexpected grant on every attempt, preserving the original data.

When changing a format, authenticate the previous envelope before conversion. Keep old records intact on failure. Never convert a damaged protected permission into a grant. A migration must account for the consequences of losing the key.

### Application updates

Only configured distribution builds check a fixed GitHub Releases feed over TLS 1.3, without cookies, browser state or credentials. GitHub sees the network address. Never infer a negotiated key exchange. A policy change cancels the check. Defer when proxy settings are unavailable or customized. No site, extension, link or space supplies a destination.

The installed app seals the publisher’s Ed25519 and ML-DSA-65 public keys. Both signatures cover the same metadata bytes including product, build, full SHA-256 Git commit ID, length and SHA-256 of the zipped notarized app. New releases also sign the three-part display version. Older feeds can show the build alone. About reports an exact build match only after authentication and never authorizes installation. Each retry verifies cached bytes against a freshly authenticated digest. Only the attempted build number persists in preferences to explain an unfinished installation. It grants no trust and clears when that build or a newer one runs. Both signatures are mandatory on macOS 26 and later. The installer streams only archive bytes into a new private file and independently checks its signed length and digest before extraction. It leaves the browser’s download metadata intact. It requires the same bundle ID, Developer ID team, notarization, exact increasing build and a successful Gatekeeper execution assessment before an atomic swap. A compromised feed can withhold releases. Loss of either signing key requires a trusted manual reinstall. Publishing requires a protected branch, release environment, provenance and reviewed inputs. See the repository's AgentTools/Releases.md.

### Chromium boundary

Plume checks the XPC peer’s signing identifier and team. CEF runs in a separate hardened, unsandboxed browser process with sandboxed renderers. The signed engine embeds the framework. Library validation remains enabled. Chromium manages its own TLS and profile encryption, including its Keychain-backed cookie protection. This storage does not provide Plume’s authenticated AES-256-GCM guarantees. No particular negotiated key exchange is assumed. Debug and Release use separate Chromium profile roots. Private contexts are memory-only. Per-site engine choices use profile-scoped digests, which do not hide sites from a dictionary search.

The shared Plume scheme runs a build pre-action in a trusted checkout. It uses the individual signing team from the ignored local configuration, checks installed files and downloads a missing version. It refuses a mismatched team, linked runtime root or damaged existing version. Keep Xcode script sandboxing on for embedding.

The automatic [CEF builds](https://cef-builds.spotifycdn.com/) check binds the release to a verified CEF branch commit, the compatible Chromium tag, and the existing wrapper and header set. The publisher's size and SHA-1 and a separately computed SHA-256 must agree across downloads. A compromised publisher could still serve a different binary. The signed Debug host runs only after the signing step ends. The publishing job can open and merge its own verified engine pull request. Before releasing the tested commit, it verifies both merge parents and the resulting tree on main. Review [uBlock releases](https://github.com/uBlockOrigin/uBOL-home/releases) separately. Each engine launch checks the extension tree except Chromium’s generated metadata. Private contexts use the built-in tracker list. Do not assume extension filtering there.

The engine disables page scripts for the entire one-use HTTP browser and whenever settings are unavailable at creation. HTTPS profiles receive the complete restriction set including temporary blocks. Native permission requests require the foreground document and current HTTPS evidence. The engine rejects embedded media prompts, mixed device and desktop masks, and standalone desktop audio. It strips optional system audio from display requests before asking for one-use consent. No screen answer is stored. One main document per ordinary window can retain media access across tabs in either engine. WebKit owns display sharing independently of the camera and microphone grants. Existing access can continue after a tab switch, but hidden tabs cannot acquire new grants. A space change, reset, quit warning or revocation releases the calling document. The native sidebar shows the verified authority and granted devices even on a different tab. Closing the source tab ends access. A Chromium main-document commit retires the previous grants without closing the replacement page. Unexpected capture without a grant still closes the page. CEF reports aggregate video and audio state, so a pending grant can remain indicated when macOS denies access without a stream change. A new navigation invalidates outstanding file and device replies. Use WebKit for forms with other frames because CEF does not identify a file chooser’s requesting frame.
