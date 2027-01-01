# Architecture

How Plume is put together, and why.

## Overview

Plume is one app, built as independent flows on a small shared base. <doc:FolderStructure> says where every file goes.

| Part | Job | May use |
|---|---|---|
| `App` | Starts the app, creates the models, opens windows, joins the flows | Everything |
| A flow | One feature, complete | `General Views`, `Utilities` |
| `General Views` | Shared views and the design system | `Utilities` |
| `Utilities` | Shared code without interface. Never knows a flow | Apple frameworks |
| `Utilities/Engine` | Everything that touches WebKit, behind protocols | WebKit |

The App Store version is a second target over the same folders. <doc:AppStore> says how each target compiles only its own code, and <doc:TouchInterface> covers `App/Touch`.

`AgentTools/plume check` checks staged app code for WebKit outside `Plume/Utilities/Engine`. See <doc:Maintenance>.

### Local assistant startup

``PlumeLaunch`` selects ``AssistantApp`` before ordinary restoration. The App layer loads the global proxy controller and connects the native ``AssistantProtocol`` standard streams to ``BrowserAssistant``. ``BrowserTool`` defines the tools and validates input. The Browser flow owns one temporary model and one decision. Only Engine walks the document. The assistant has no ordinary tabs, history, extensions or sync. An encrypted proposal can request a separately confirmed change through an ordinary window’s existing services. See <doc:BrowserFlow>.

### Links between parts that are allowed

The table above says who may use whom. A few links go sideways on purpose. They only show something and decide nothing about security, so splitting them would add code without making Plume safer:

| Who | Uses | Why |
|---|---|---|
| Browser | `TabIcon` of Tabs | The address bar shows the same small picture as the tab |
| Tabs | `SpaceChooser`, `SpaceDots`, `SidebarSwipe` and `SpaceListing` of Spaces | The sidebar holds both, on the Mac and in the Mac style of an iPad |
| Tabs | `BrowserModel` of Browser | Printing and the first load exist only for web pages, not for the other kinds of ``TabContent`` |
| Site panel, Start page | `SettingsModel` and `PrivacySection` of Settings | One preference, one place |
| Settings | `LayoutStyle` and `AddressSide` in `App/Touch` | The choice belongs to the window that draws it |

A rule that protects the person never depends on a flow. It has one owner in `Utilities`, and flows and both engines ask it: ``DownloadPolicy`` for names, types and the download mark of files, ``LinkApplications`` and ``LinkBrowser`` for apps that may receive a link, ``ShortName`` for text from outside, and ``QuestionTiming`` for how long a question must be readable. `Utilities` itself uses no flow and no view.

### The shape of a flow

- **One state owner:** `<Flow>Model`, a `@MainActor @Observable final class`. The logic lives there. Views show its state and call its methods.
- **Flows never call each other.** The `App` layer coordinates operations that span flows, such as opening a tab from the shelf.
- **Data** is plain: `nonisolated struct`, `Sendable`, `Equatable`. The app's default isolation is the main actor, so data says otherwise on purpose.
- **Services** are the only way to the outside. Each is a protocol with a real version and a fake one. The model gets it through its initializer and
  never knows which it got. `App` chooses.
- **Fakes** never ship: Release builds leave out every `Fakes` and `Fixtures` folder (`EXCLUDED_SOURCE_FILE_NAMES`).
- **The root view** is `<Flow>View`. It only arranges. Sub views get just the values they draw, never a whole model when one value is enough.
- A long `body` becomes separate views in `Sub Views`, not computed `some View` properties.

### SwiftUI first

Build new controls and screens in SwiftUI. Use AppKit only for required Mac behavior, better accessibility or a measured performance advantage.
Keep each bridge small and document why it exists. On touch devices the browser interface stays in SwiftUI.

Keep the native hosts for browser pages, Peek and extension dashboards. Keep AppKit for window management, traffic lights,
floating video placement, printing and file dialogs. SwiftUI owns the surrounding controls and reflects the engine’s observable state.

Revisit other bridges with each major SDK release. Prefer SwiftUI when it preserves keyboard input, gestures, accessibility,
privacy and performance on every supported macOS version. Compare the same interactions before and after the change.

### UIKit on iPhone and iPad

SwiftUI draws every control. UIKit appears only where the system offers nothing else, and only for these purposes:

| Purpose | Where |
|---|---|
| Hold a page, its color, menus, scrolling and printing, because WebKit gives them as UIKit types | `Utilities/Engine`, `Utilities/Platform.swift`, `PageHost`, `SnapshotView`, `Stage`, and the stand-in page for tests |
| Recognize a swipe from the side, or a tab pulled out of the sidebar, before a list or a website takes the touch | `EdgeSwipe`, `SidebarCarry` |
| Receive Home Screen quick actions, described in <doc:TouchInterface> | `HomeActions`, `TouchApp` |
| Ask for a moment to finish saving after the app leaves the screen | `TouchLaunch` |
| Copy an address, and learn whether a site waits on the clipboard without reading it | `Stage+Clipboard`, `ClipboardWatch`, `LibraryEntryRow` |
| Offer Add to Home Screen in the share sheet | `ShareSheet` |
| Show the pictures that Metal draws for the feather game | `FlockCanvas` |
| Open the system’s settings for the default browser, and tell an iPad from an iPhone | `SettingsSheet`, `StageView` |
| Open Plume’s page in the system’s settings when a device is blocked there | `PageNoticeCard` |

Each file says why in a `plume-allow` comment above its first UIKit type. SwiftUI and WebKit bring these types along without an import, so the checks look for the types themselves. A new purpose needs the owner’s agreement and a row here.

The key window listens for Control release and key downs through the same local AppKit monitor. The SwiftUI modifier callback missed release when the focused web page yielded to the switcher. The monitor can handle Tab or Command-W before the page consumes them. Space changes use the precise wheel phase, ignore momentum and leave vertical scroll events intact. The sidebar listens only for entry and exit in two key-window tracking areas. It ignores a drag over the edge without intercepting page clicks.

On the Mac, the start page, pin editor, command bar, Find and Library use ``SearchField``. On macOS 27.3 the temporary shared field editor reported a parent that did not list it, even with the rounded SwiftUI style. One local editor exposes just the named text field for assistive technology. It leaves marked text to the input method before handling Return, arrows or Escape. It checks the actual field editor before restoring focus after a page loads. Use SwiftUI labels first. The native split and sheet containers also need names because their labels are separate from the labels on their SwiftUI children.

A choice button builds its native menu at activation. SwiftUI supplies the label and actions. The hosting menu lets assistive input and a pointer press open the same choices.

### The web view

Use `WKWebView` inside an `NSViewRepresentable`, or a `UIViewRepresentable` on iPhone and iPad. SwiftUI's `WebView` and `WebPage` (macOS 26) are newer and simpler, but Plume needs:
- extensions, which ask each tab for its `WKWebView` (`WKWebExtensionTab.webView(for:)`),
- snapshots for the genie and the tab overview,
- saved state for sleeping tabs (`interactionState`),
- the private switches below.

The Xcode 27 SDK supports image export from `WebPage`. It still exposes neither `interactionState` nor the `WKWebView` required by extension tabs for content injection. See <doc:BrowserFlow>.

A web view is expensive. One object owns each one, views only borrow it, and moving it between places never recreates it.

``PageEngine`` accepts a ``PageCommand`` from the browser and exposes ``PageNavigation`` for observation. Only the engine sees WebKit callbacks. Closing the page removes its observations and clears the committed location.

### Tabs

A tab is a small value with an identity, an address, pin and sleep preferences, and a state: *open*, *asleep* or *closed*. Only open tabs have a web view.
Pinned tabs survive closing. Others are gone. At launch only the visible tab loads. See <doc:TabsFlow>.

### Extensions

Plume finds Safari web extensions in the apps installed in Applications. See <doc:ExtensionsFlow>. WebKit loads a Safari extension from its signed provider bundle using `WKWebExtension(appExtensionBundle:)`.

- **Scheme.** Register `safari-web-extension` with `WKWebExtension.MatchPattern.registerCustomURLScheme(_:)` before setting the base URL. uBlock Origin Lite uses the scheme to select Safari behavior. This avoids unnecessary rule compilation. Strict blocking remains off, so blocking requests to a host does not imply a warning before navigating to it.
- **Startup.** Schedule extensions individually after the first page becomes visible, outside animations. `WKWebExtensionController.load(_:)` can start background work on the main thread. Extension rules cannot block earlier requests retroactively. Plume applies its smaller built-in list before starting a remote load. Measure both phases using <doc:Performance>.
- **Identity.** Generate a fresh host per launch and space. A page can observe extension resources and could correlate visits through a persistent host. Keep the extension and controller identifiers stable to preserve storage and avoid rebuilding lists.

Chromium runs extensions from the Chrome Web Store. ``ChromeStore`` downloads a package, ``ChromePackage`` checks its signatures, ``ChromeArchive`` unpacks it and ``ChromeExtension`` prepares the files, all inside Plume’s sandbox. The engine copies the prepared folder and loads it with Chromium’s own switch at its next start. A page drawn without a window has no tab, window or toolbar in Chromium, so `plume-support.js` supplies those functions and ``ChromeTabs`` answers them. ``ChromePanel`` shows an extension’s popup and settings. See <doc:ExtensionsFlow>. ``SecurityLists`` uses the same package check to keep Chromium’s list of refused certificates current. See <doc:Security>.
- **Storage.** The controller owns extension storage. The controller’s default website data store holds page data such as `localStorage`. Clearing website data can leave extension storage intact. Test each deletion scope separately.
- **Tab state.** Report changes in address, title and loading state through `didChangeTabProperties(_:for:)` and keep the selected tab and window current.

### The genie

The browser coordinates the trip through ``ShelfTransition``. The tab opens immediately. Only the overlay animates. Its clock pauses at the final frame and the page takes over in 100 ms. The engine applies the ordinary sleep checks before returning an image. No second snapshot cache exists. A missing image uses the pin color. See <doc:StartPageFlow>.

### Smoked glass and the start page

The sidebar uses regular glass. The start page uses ``StartBackdrop``, a small AppKit bridge to `NSVisualEffectView`. SwiftUI has no counterpart to its `fullScreenUI` material, which blurs strongly and keeps the colors behind the window. The bridge has no state and never changes after it appears. Keep the background stable while the shelf moves. Use a transparent window with a clear background for translucency and a solid fill for Reduce Transparency. Check the active and inactive states over synthetic backgrounds as described in <doc:Look>.

### The shelf's magnification

The shelf belongs to <doc:StartPageFlow>. Each visible pin has a stable identity and its own button. The row owns pointer and keyboard state. Its changes leave the rest of the window alone. The system handles entry and exit animations. The clock is a view of its own, so a new minute draws nothing else. A blank tab needs no page engine.

### Private switches

WebKit replaces the whole network policy on each write. Plume keeps existing flags outside its four privacy flags and verifies the full result. With HTTPS-only already set (4), enabling the four gives 453 and turning them off leaves 4.

All live in `Plume/Utilities/Engine/PrivateWebKit.swift` behind ``PrivateWebKit``. The bridge enumerates declared methods on each class and its superclasses without running Objective-C's dynamic resolver. It checks the type encoding, requiring the Apple silicon `BOOL` encoding (`B`) on both arm64 and arm64e. A signed byte (`c`) fails validation. A setter validates its getter before changing the value and reports a missing method, incompatible signature, or read-back mismatch in its ``PrivateWebKit/SwitchResult``. If a mismatched policy write changed existing protections, the bridge restores their previous value and checks it again. If restoration fails, ``PrivateWebKit/SwitchResult/restorationFailed(selector:)`` tells the caller to abandon navigation with those preferences. The window defers the request for one second in a cancellable utility task. ``PrivateWebKit/LaunchProbe`` performs one lookup off the main actor and shares the cached result with all windows.

WebKit's open-source `WKWebpagePreferencesPrivate.h`, `WKWebpagePreferences.mm`, and `WKPreferencesPrivate.h` confirm the privacy policy, adaptive dark mode, and per-site opt-out selectors. The appearance detection selectors and reported cases were verified on the macOS 27.3 WebKit runtime.

| Purpose | Object | Methods |
|---|---|---|
| Adaptive dark mode | `WKPreferences` | `_setAXCustomColorModeEnabled:` / `_axCustomColorModeEnabled` |
| Turn it off for one site | `WKWebpagePreferences` | `_setForceDisableAXCustomColorMode:` / `_forceDisableAXCustomColorMode` |
| Detect pages that are already dark | `WKPreferences`, then read on `WKWebView` | `_setDetectsPredominantPageAppearance:` / `_detectsPredominantPageAppearance`, `_predominantPageAppearance` (`0` unknown, `1` light, `2` dark CSS, `3` native dark `color-scheme`) |
| Fingerprinting and privacy protection | `WKWebpagePreferences` | `_setNetworkConnectionIntegrityPolicy:` / `_networkConnectionIntegrityPolicy` |

Confirmed `_WKWebsiteNetworkConnectionIntegrityPolicy` bit values in WebKit's source (``PrivateWebKit/NetworkConnectionIntegrityPolicy/plumeDefault`` = `449`):
- `1 << 0` (`1`): `_WKWebsiteNetworkConnectionIntegrityPolicyEnabled` → `WebCore::AdvancedPrivacyProtections::BaselineProtections`
- `1 << 6` (`64`): `_WKWebsiteNetworkConnectionIntegrityPolicyEnhancedTelemetry` → `WebCore::AdvancedPrivacyProtections::FingerprintingProtections` (canvas/audio/hardware noise)
- `1 << 7` (`128`): `_WKWebsiteNetworkConnectionIntegrityPolicyRequestValidation` → `WebCore::AdvancedPrivacyProtections::EnhancedNetworkPrivacy`
- `1 << 8` (`256`): `_WKWebsiteNetworkConnectionIntegrityPolicySanitizeLookalikeCharacters` → `WebCore::AdvancedPrivacyProtections::LinkDecorationFiltering`

The dark mode switch also darkens pages when the Mac is in light mode, so Plume must turn it on only in dark mode.
Adaptive dark mode arrived with macOS 27.3. On older systems sites simply keep their colors.

### What needs more than macOS 26

Check availability against the selected SDK and exercise the fallback on the oldest supported system.

| Feature | Needs | On macOS 26 |
|---|---|---|
| Liquid Glass, `NSGlassEffectView`, `glassEffect` | 26.0 | Works |
| Extensions, `WKWebExtensionController` | 15.4 | Works |
| Hardened mode for risky sites, `securityRestrictionMode` | 26.4 | Hide the option below 26.4 |
| Enhanced Security settings that end in `-string` | 26.4 | The older whole-number forms, see <doc:xcode-security-settings> |
| Global Privacy Control, `globalPrivacyControlEnabled` | 27.0 | Not sent |
| SwiftUI `reorderable()`, swipe actions outside lists | 27.0 | Own drag handling, or skip |
| Adaptive dark mode (private) | 27.3 | Sites keep their colors |
| `MXMetricManager` | Ends at 27.3 | Don't use it |

### Data

Keep cookies and caches with the engine that created them. Chromium uses its own request contexts. WebKit uses one `WKWebsiteDataStore(forIdentifier:)` per ordinary Release space. Debug browsing uses an in-memory store. See <doc:SpacesFlow>. Plume's own data (spaces, tabs, archived destinations, history,
bookmarks) is in SwiftData, written off the main thread. Each flow keeps its records in `Models/Data` and its store in `Models/Services`. Private windows use `WKWebsiteDataStore.nonPersistent()` and keep browsing records in memory. A separate private download list writes only requested files with their required security metadata. See <doc:DownloadsFlow> and the cryptography policy in <doc:Security>.

External link rules use a separate authenticated preference on the storage actor. See <doc:LinkRulesFlow>.

``LocalStorage`` serializes ordinary operations. Each call creates a fresh context on the actor and saves changes before returning. ``LocalMigration`` recognizes the two layouts from before encryption only to stop before anything changes. The configuration name stays the same as theirs. The current schema adds ``StorageIdentity``. Verify the Keychain item before reading protected data. Only an empty installation can initialize a key. Reject unencrypted records without importing them. The app joins these records for offline backup in ``LocalBackup``. See <doc:LibraryFlow>.

### Pinch gestures

In Plume, ``PagePinch`` locks the route on the first movement. ``OverviewPresentation`` connects the foreground document to a window-specific ``TabOverview``. It hides the grid for native decisions and invalidates the presentation when selection changes. ``OverviewLayout`` uses the content frame inside the sidebar reservation. See <doc:TabsFlow>.

### Temporary links

``PreviewLink`` carries a validated address and normalized pointer position. ``PeekPresentation`` limits the lifetime of an overlay to the requesting document. ``MiniWindow`` has a nonrestoring scene only in Debug. Ordinary incoming links use full tabs after routing. Both reuse the same native preview header. See <doc:PeekFlow>.

### Compact video window

The ordinary window keeps its original document and uses a temporary floating level. AppKit moves it after SwiftUI mounts the compact playback controls. No separate player, network request or screen capture is involved in playback. See <doc:FloatingVideoFlow>.

### Optional iCloud sync

The app assembles <doc:SyncFlow> from ordinary registries. The storage actor reads only bookmark blocks and profile metadata. CloudKit access starts only after consent for the signed database. Each database has its own success date and encrypted checkpoint. Device identity and key distribution remain Apple services.

### Two page engines

The space’s ``EngineChoice`` selects an engine for each new web page: the most specific ``EngineRule`` for the site or a parent domain, then the space default. ``ChromiumEngine`` connects to one embedded XPC service on demand. The service starts a separate signed application hosting CEF. ``ChromiumView`` displays shared IOSurfaces and forwards native input. Each space gets a separate request context. Hiding a page stops presentation. Minimizing, hiding or fully covering its window only stops drawing, so sound, calls and questions continue. Closing the last Chromium page starts a cancellable 30-second idle period before shutdown. Reopening during the grace period reuses the connection.

launchd stops an app’s XPC services as soon as the app exits. After the last quit decision, Plume asks the engine to save each profile’s cookies and exit, and waits up to six seconds for it to disconnect. The engine waits up to three seconds for the cookie writes before closing its pages. Without this, Chromium could lose its most recent cookie changes. Sites that rotate sign-in cookies, such as Google, then sign out on the next launch. The service also joins the person’s login session through `JoinExistingSession`, because Chromium needs the login keychain to save any cookie.

launchd also runs an XPC service at background priority while no message is outstanding. The engine keeps each page’s opening message until that page closes, which holds the service at the priority of the app that uses it. Without this, Chromium’s audio threads start late and calls crackle.

The engine carries no store extension. Before Chromium starts, and while it holds the profile lock, the engine applies waiting installations and removals, then checks each folder’s files and identifier again. A change needs a restart of the engine, which reopens its pages.

### Updating Plume

The first space’s session owns one ``BrowserUpdates`` check, and every other space uses the same one, so a warning or a finished download appears in all of them. ``AboutWindow`` observes it without taking ownership of the download. Closing the window leaves the work running. After the last quit decision, Plume hides its windows, drains pending work and starts the hardened installer if a verified release is ready. The helper initializes AppKit immediately so the host receives its launch acknowledgement before the helper waits for the host to exit. It takes no paths or commands and can only exchange the enclosing Plume.app in a conventional Applications folder. The browser keeps App Sandbox and never downloads an engine into a running process.
