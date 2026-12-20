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

`AgentTools/plume check` checks staged app code for WebKit outside `Plume/Utilities/Engine`. See <doc:Maintenance>.

### Local assistant startup

``PlumeLaunch`` selects ``AssistantApp`` before ordinary restoration. The App layer loads the global proxy controller and connects the native ``AssistantProtocol`` standard streams to ``BrowserAssistant``. ``BrowserTool`` defines the tools and validates input. The Browser flow owns one temporary model and one decision. Only Engine walks the document. The assistant has no ordinary tabs, history, extensions or sync. An encrypted proposal can request a separately confirmed change through an ordinary window’s existing services. See <doc:BrowserFlow>.

### The shape of a flow

- **One state owner:** `<Flow>Model`, a `@MainActor @Observable final class`. The logic lives there. Views show its state and call its methods.
- **Flows never call each other.** When one needs another, such as the shelf opening a tab, it asks through `App/AppRouter.swift`.
- **Data** is plain: `nonisolated struct`, `Sendable`, `Equatable`. The app's default isolation is the main actor, so data says otherwise on purpose.
- **Services** are the only way to the outside. Each is a protocol with a real version and a fake one. The model gets it through its initializer and
  never knows which it got. `App` chooses.
- **Fakes** never ship: Release builds leave out every `Fakes` and `Fixtures` folder (`EXCLUDED_SOURCE_FILE_NAMES`).
- **The root view** is `<Flow>View`. It only arranges. Sub views get just the values they draw, never a whole model when one value is enough.
- A long `body` becomes separate views in `Sub Views`, not computed `some View` properties.

### SwiftUI first

Build new controls and screens in SwiftUI. Use AppKit only for required Mac behavior, better accessibility or a measured performance advantage.
Keep each bridge small and document why it exists. Do not use UIKit.

Keep the native hosts for browser pages, Peek and extension dashboards. Keep AppKit for window management, traffic lights,
floating video placement, printing and file dialogs. SwiftUI owns the surrounding controls and reflects the engine’s observable state.

Revisit other bridges with each major SDK release. Prefer SwiftUI when it preserves keyboard input, gestures, accessibility,
privacy and performance on every supported macOS version. Compare the same interactions before and after the change.

The key window listens for Control release and key downs through the same local AppKit monitor. The SwiftUI modifier callback missed release when the focused web page yielded to the switcher. The monitor can handle Tab or Command-W before the page consumes them. Space changes use the precise wheel phase, ignore momentum and leave vertical scroll events intact. The sidebar listens only for entry and exit in two key-window tracking areas. It ignores a drag over the edge without intercepting page clicks.

The start page, pin editor, command bar, Find and Library use ``SearchField``. On macOS 27.3 the temporary shared field editor reported a parent that did not list it, even with the rounded SwiftUI style. One local editor exposes just the named text field for assistive technology. It leaves marked text to the input method before handling Return, arrows or Escape. It checks the actual field editor before restoring focus after a page loads. Use SwiftUI labels first. The native split and sheet containers also need names because their labels are separate from the labels on their SwiftUI children.

A choice button builds its native menu at activation. SwiftUI supplies the label and actions. The hosting menu lets assistive input and a pointer press open the same choices.

### The web view

Use `WKWebView` inside an `NSViewRepresentable`. SwiftUI's `WebView` and `WebPage` (macOS 26) are newer and simpler, but Plume needs:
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

Tried in step 1.1 with a sandboxed test app (`Lab`), and implemented in <doc:ExtensionsFlow>. `WKWebExtension(appExtensionBundle:)` loads a Safari extension straight
from the app it came with in `/Applications`. The sandbox allows it without a file entitlement and without asking, so there is no copy to keep up to date.

- **Safari's kind of address.** An extension recognizes its browser by the scheme of its own address. WebKit's default is `webkit-extension`, which
  uBlock Origin Lite takes for Chrome: it then adds its strict-block rules at each launch, and WebKit compiles every list again. So `baseURL` uses
  `safari-web-extension`, registered first with `WKWebExtension.MatchPattern.registerCustomURLScheme(_:)`. <doc:Performance> has the difference.
  The price is the same as in Safari: without strict blocking, uBlock stops what a page loads from a blocked site but doesn't warn before opening that site itself.
- **Loading holds the main thread.** Creating the extension is asynchronous, but `WKWebExtensionController.load(_:)` isn't, and it starts the background page
  inside the call. With a new address most of that work comes a moment later, still on the main thread. So extensions
  load one at a time, after the first page is visible, and never during an animation.
- **A new address at every launch, and one for each space.** The host is random and never saved. A page can read it from any picture an extension adds to that page, as
  SponsorBlock does, so a lasting host would identify the owner even after the site's data is deleted. The change loses nothing: WebKit moves what the extension
  saved to the new address. What stays the same is `uniqueIdentifier` and the controller's `identifier`. With a new controller identifier WebKit compiles the lists again.
- **Extensions save in two places.** Their own extension storage belongs to the controller. Their page storage (`localStorage`) lives with the website data of the
  controller's `defaultWebsiteDataStore`, so emptying all of a space's website data empties it too, while extension storage stays. "Clear everything" and "delete this
  site's data" have to decide about extensions on purpose: see steps 5.1 and 5.2.
- **Blocking starts late.** The lists begin to work between 2.5 and 2.8 seconds after launch, and about 7 seconds when they have to be compiled. A page that is already open becomes
  protected without reloading, but what it loaded before isn't blocked. Plume installs its small block list before a remote load can start. Its four hosts cover only part of the extension list.
- **One tab, one window** is enough for both extensions to work: an object for each that says which web view, address, title and window belong to it,
  whether it finished loading, and which tabs are open and selected.
  That is enough for what was tried, not for a browser. Apple asks the app to report every change of a tab's address, title or loading state with
  `didChangeTabProperties(_:for:)`, which `Lab` doesn't do. Step 5.1 does.

### The genie

The browser coordinates the trip through ``ShelfTransition``. The tab opens immediately. Only the overlay animates. Its clock pauses at the final frame and the page takes over in 100 ms. The engine applies the ordinary sleep checks before returning an image. No second snapshot cache exists. A missing image uses the pin color. See <doc:StartPageFlow>.

### The Lab prototype

Tried in step 1.2 in `Lab`. Step 3.5 builds it into Plume.

- **The web view never goes through the effect.** Apple warns that SwiftUI's shader effects can't draw views made by AppKit. A picture from `takeSnapshot(configuration:)` flies,
  and the live page waits under the sheet: invisible, at its full size and already painted. Taking over only changes how visible each one is. In the real window the arrived
  sheet and the live page differ by at most 3 of 255 steps of color, in light and dark, so the change can't be seen.
- **One shader does everything**, with `layerEffect(_:maxSampleOffset:isEnabled:)`: the outline, smooth edges, shrunken text and the shadow, without an extra pass for the blur.
  `distortionEffect(_:maxSampleOffset:isEnabled:)` can only move pixels, so it leaves jagged text. `Shader.compile(as:)` prepares it before the first flight.
- **What flies has to be one picture.** SwiftUI runs the shader once for each part of the content, and each gets its own shadow. `drawingGroup(opaque:colorMode:)` makes it one, and
  `compositingGroup()` wasn't enough.
- **Progress is one number** from 0 to 1, calculated from the time. Everything drawn depends only on it, so turning around needs no special case and can't jump.
- **The sheet lies in an overlay.** It has a fixed size, and as part of the layout it made the window larger with every flight.
- **The sheet's icon follows from the site**, and isn't remembered on its own. Two copies of it made the sheet come out of somebody else's icon.
- **What the sheet covers can't be reached**: not with the pointer, the keyboard or VoiceOver. Stopping only clicks isn't enough.
- **Going back waits at most 0.25 s for the picture.** It takes a few milliseconds, but a page that hangs may never give one. Then the sheet leaves with the site's color, and a picture
  that comes later is ignored.
- **A page counts as ready** when the load that was asked for has finished and a tiny picture of it has arrived, which means WebKit has painted it.

**Looking at it.** `LabCamera` takes a picture of `Lab`'s own window with ScreenCaptureKit, which macOS allows without asking. Launch with `-lab-picture 3`, and it prints one after 3 seconds.
It can't show what is behind a see-through window: use a UI test's `XCUIElement.screenshot()` for that, as step 1.3 did. `Lab` has to be in front: WebKit stops drawing a page whose window is covered.

### Smoked glass and the clear start page

Tried in step 1.3 in `Lab/Surfaces`. The sidebar uses regular glass. ``StartContrast`` extends the fixed sidebar’s regular glass and tint across the start page. A single backdrop stays in place when the shelf title moves between pins. The system composites other windows behind the page. Plume never samples the desktop or captures its contents for this effect. Only the shelf uses Clear Liquid Glass. See <doc:Look> and <doc:Performance>.

- **No public setting for blur strength.** Only Apple's ready materials and the two styles of Liquid Glass. No private API was used.
- **The window has to be see-through.** `NSWindow.isOpaque = false`, a clear `backgroundColor`, then `invalidateShadow()`. With Reduce Transparency it's opaque again, with solid colors.
- **Behind the window.** `NSVisualEffectView` blurs the desktop when its `blendingMode` is `.behindWindow`, which Apple recommends for `.underWindowBackground`. Even so, `.sidebar` and `.underWindowBackground` stay one even color in light mode over a bright or a colorful wallpaper, and only get a little darker over a very dark one.
- **SwiftUI's materials reach behind a clear window too.** Apple's page for `Material` says they blur only what is inside the app. On macOS 27.3 `.regularMaterial` and `.ultraThinMaterial` also blurred the wallpaper behind a clear window, and so did `containerBackground(_:for: .window)` with either of them, without any change to the `NSWindow`. That works today, but the documentation doesn't promise it, so it can change.
- **Liquid Glass holds its content.** In AppKit the content goes into `NSGlassEffectView.contentView`, the only thing Apple promises to draw inside the glass. In SwiftUI `glassEffect(_:in:)` goes on the content itself, with `.identity` when it's off. The first version had it in a `.background` inside a `GlassEffectContainer`, and the glass was seen above the text, blurring it. That wasn't tried again.
- **Availability.** `NSGlassEffectView` and `glassEffect(_:in:)` start with macOS 26.0. `effectIsInteractive` needs macOS 27.0 and stays at its default, which is off.
- **Accessibility in Lab.** Each static preview has one image label inside the view that draws it. Combining the entire AppKit glass wrapper into one element instead caused a parent and child mismatch in the macOS 27.3 audit. The popup pickers expose the same choices as radio buttons bound to the same selection. The audit had reported missing actions for the standard popups. Recheck these on newer systems.
- **Fixed wallpapers.** `Lab` draws its three test wallpapers in a second window right below its own, so every surface meets the same thing a real desktop would be.
- **Pictures of see-through windows have to come from the screen.** A picture taken with ScreenCaptureKit of only `Lab`'s windows showed every `NSVisualEffectView` as one flat color, the same over all three wallpapers. On the screen they change with the wallpaper, in light mode only over a very dark one.

### The shelf's magnification

The native <doc:StartPageFlow> uses the geometry from the Lab study. Each visible pin has a stable identity and its own button. The row owns pointer and keyboard state. Its changes leave the rest of the window alone. The system handles entry and exit animations. The date listens for a calendar day change. A blank tab needs no page engine.

The following details describe the adjustable Lab prototype in `Lab/Shelf`.

- **Math stays free of views.** `ShelfTuning`, `ShelfLayout`, and `ShelfMotion` are plain `nonisolated` `Sendable` value types. `ShelfLayout` anchors the pointer on the resting row and lays out grown icons outward from that point. It places the anchored icon directly to avoid accumulated rounding errors. Each gap has one shared hit boundary, with its midpoint assigned to the icon on the right.
- **Closed-form exponential smoothing.** `ShelfMotion` evaluates exact exponential decay from the last input timestamp (`28` ms for position, `55` ms for growth) rather than accumulating frame deltas, so 60 Hz, 120 Hz, and late frames follow the same curve.
- **Nothing runs at rest, and nothing outside the row redraws.** `ShelfRow` wraps `ShelfIcons` in `TimelineView(.animation(paused: !model.isMoving))` and stops the timeline once `motion.end` passes via an owned, cancellable `Task` cancelled on `.onDisappear`. Keeping `motion` excluded from `@Observable` tracking prevents high-rate pointer events from invalidating SwiftUI between display frames: the active timeline reads the latest state once per refresh, and a `settledRevision` counter handles instant zero-duration transitions.
- **Icons rasterize at the selected peak size.** Each `ShelfIcon` is drawn at `tuning.largest` (70 points by default) and scaled down via `.scaleEffect(icon.side / largest, anchor: .bottomLeading)`. The slider and reset button update the same tuning value used for hover and keyboard focus.
- **Clicks resolve on release, and keyboard shares the row.** Because macOS sends drag events while the mouse button is down, a zero-distance `DragGesture` tracks press state and activates whichever icon lies under the pointer on release. `.focusable()` gives the shelf a single Tab stop (with `.focusEffectDisabled()` and a per-icon focus ring); Left/Right arrows move and magnify icons, Return/Space opens the focused icon, and each icon exposes a VoiceOver button with its title, open state, and activate action.
- **Reduce Motion keeps icons at rest size.** Growth clamps to `0` while the floating title stays `10` pt above `max(floor + icon.side, plateHeight)` so it clears the glass plate's top border.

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

Checked against Apple's pages and the macOS 27.3 SDK on 16 December 2026.

| Feature | Needs | On macOS 26 |
|---|---|---|
| Liquid Glass, `NSGlassEffectView`, `glassEffect` | 26.0 | Works |
| Extensions, `WKWebExtensionController` | 15.4 | Works |
| Hardened mode for risky sites, `securityRestrictionMode` | 26.4 | Hide the option below 26.4 |
| Enhanced Security settings that end in `-string` | 26.4 | The older whole-number forms, see <doc:xcode-security-settings> |
| Location permission per site | 27.0 | The older WebKit delegate always denies. See <doc:SitePanelFlow>. |
| Global Privacy Control, `globalPrivacyControlEnabled` | 27.0 | Not sent |
| SwiftUI `reorderable()`, swipe actions outside lists | 27.0 | Own drag handling, or skip |
| Adaptive dark mode (private) | 27.3 | Sites keep their colors |
| `MXMetricManager` | Ends at 27.3 | Don't use it |

### Data

Pages, cookies and caches belong to WebKit: one `WKWebsiteDataStore(forIdentifier:)` per ordinary Release space. Debug browsing uses an in-memory store. See <doc:SpacesFlow>. Plume's own data (spaces, tabs, archived destinations, history,
bookmarks) is in SwiftData, written off the main thread. Each flow keeps its records in `Models/Data` and its store in `Models/Services`. Private windows use `WKWebsiteDataStore.nonPersistent()` and keep browsing records in memory. A separate private download list writes only requested files with their required security metadata. See <doc:DownloadsFlow> and the cryptography policy in <doc:Security>.

External link rules use a separate authenticated preference on the storage actor. See <doc:LinkRulesFlow>.

``LocalStorage`` serializes ordinary operations. Each call creates a fresh context on the actor and saves changes before returning. ``LocalMigration`` recognizes the tab-only store and adds space metadata and library blocks. The original configuration name stays the same. The third schema adds ``StorageIdentity``. Before the first protected operation the app verifies the Keychain item or converts legacy tabs, space metadata and library blocks in a single transaction. The app joins these records for offline backup in ``LocalBackup``. See <doc:LibraryFlow>.

### Pinch and floating video

In Plume, ``PagePinch`` locks the route on the first movement. ``OverviewPresentation`` connects the foreground document to a window-specific ``TabOverview``. It hides the grid for native decisions and invalidates the presentation when selection changes. ``OverviewLayout`` uses the content frame inside the sidebar reservation. See <doc:TabsFlow>.

In Lab's “1.6 Pinch and floating video”, Command-9 opens two tab choices. Command-1 selects the movie and Command-2 selects the notes. The first nonzero change in a magnify gesture selects the route until release or cancellation. An inward pinch at 1× fades the page, opening the overview on release at half progress. Changing tabs cancels the gesture. Later events are ignored until the next gesture begins. Other pinches use WebKit's centered magnification from 1× to 5×. Built-in pinch handling is off to avoid applying a change twice. Horizontal navigation gestures stay enabled.

The movie is a silent 30-second H.264 clip made for Lab. A task reads the bundled clip off the main actor and embeds it in a local page with scripts blocked. Each tab uses an in-memory store. The public WebKit switch for Picture in Picture lists no macOS support. The video context menu offered the command but disabled it. See <doc:Choices>.

### Temporary links

``PreviewLink`` carries a validated address and normalized pointer position. ``PeekPresentation`` limits the lifetime of an overlay to the requesting document. ``MiniWindow`` has a nonrestoring scene only in Debug. Ordinary incoming links use full tabs after routing. Both reuse the same native preview header. See <doc:PeekFlow>.

### Sign-in experiment

Lab's “1.7 Signing in” loads a simulated HTTPS response on a reserved example domain with an in-memory store. The page blocks form submission and external resources. Its script checks passkey capabilities and requests an assertion only for a random ID after a button press. It never reads the fields or forwards results to native code. Launching this experiment directly skips window capture. The picker disables it during picture and pinch replay runs so a delayed capture cannot follow a switch into sign-in. See <doc:Choices> for what the system offered.

### Compact video window

The ordinary window keeps its original document and uses a temporary floating level. AppKit moves it after SwiftUI mounts the compact playback controls. No separate player, network request or screen capture is involved in playback. See <doc:FloatingVideoFlow>.

### Optional iCloud sync

The app assembles <doc:SyncFlow> from ordinary registries. The storage actor reads only bookmark blocks and profile metadata. CloudKit access starts only after consent for the signed database. Each database has its own success date and encrypted checkpoint. Device identity and key distribution remain Apple services.

### Two page engines

The space’s ``EngineChoice`` selects an engine for each new web page. ``ChromiumEngine`` connects to one embedded XPC service on demand. The service starts a separate signed application hosting CEF. ``ChromiumView`` displays shared IOSurfaces and forwards native input. Each space gets a separate request context. Hiding a page stops presentation. Closing the last Chromium page starts a cancellable 30-second idle period before shutdown. Reopening during the grace period reuses the connection.

The release workflow seals the reviewed extension starter files inside the outer app. A clean engine copies them once into version-specific storage, checks the tree before and after the copy and refuses a damaged installation.

### Updating Plume

The ordinary session owns one ``BrowserUpdates`` check. ``AboutWindow`` observes it without taking ownership of the download. Closing the window leaves the work running. After the last quit decision, Plume hides its windows, drains pending work and starts the hardened installer if a verified release is ready. The helper initializes AppKit immediately so the host receives its launch acknowledgement before the helper waits for the host to exit. It takes no paths or commands and can only exchange the enclosing Plume.app in a conventional Applications folder. The browser keeps App Sandbox and never downloads an engine into a running process.
