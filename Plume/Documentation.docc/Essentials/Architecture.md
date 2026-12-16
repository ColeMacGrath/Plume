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

`tools/step check` refuses WebKit outside `Plume/Utilities/Engine`.

### The shape of a flow

- **One state owner:** `<Flow>Model`, a `@MainActor @Observable final class`. The logic lives there. Views show its state and call its methods.
- **Flows never call each other.** When one needs another, such as the shelf opening a tab, it asks through `App/AppRouter.swift`.
- **Data** is plain: `nonisolated struct`, `Sendable`, `Equatable`. The app's default isolation is the main actor, so data says otherwise on purpose.
- **Services** are the only way to the outside. Each is a protocol with a real version and a fake one. The model gets it through its initializer and
  never knows which it got. `App` chooses.
- **Fakes** never ship: Release builds leave out every `Fakes` and `Fixtures` folder (`EXCLUDED_SOURCE_FILE_NAMES`).
- **The root view** is `<Flow>View`. It only arranges. Sub views get just the values they draw, never a whole model when one value is enough.
- A long `body` becomes separate views in `Sub Views`, not computed `some View` properties.

### The web view

Use `WKWebView` inside an `NSViewRepresentable`. SwiftUI's `WebView` and `WebPage` (macOS 26) are newer and simpler, but Plume needs:
- extensions, which ask each tab for its `WKWebView` (`WKWebExtensionTab.webView(for:)`),
- snapshots for the genie and the tab overview,
- saved state for sleeping tabs (`interactionState`),
- the private switches below.

Check this again in step 2.1 against Apple's current pages. If `WebPage` now covers all four, tell the owner before choosing.

A web view is expensive. One object owns each one, views only borrow it, and moving it between places never recreates it.

### Tabs

A tab is a small value with an identity, an address, a title and a state: *open*, *asleep* or *closed*. Only open tabs have a web view.
Pinned tabs survive closing. Others are gone. At launch only the visible tab loads.

### Private switches

All in `Plume/Utilities/Engine/PrivateWebKit.swift`, each behind a check that the method exists. These were tried on macOS 27.3 during planning:

| Purpose | Object | Method |
|---|---|---|
| Adaptive dark mode | `WKPreferences` | `_setAXCustomColorModeEnabled:` |
| Turn it off for one site | `WKWebpagePreferences` | `_setForceDisableAXCustomColorMode:` |
| Notice pages that are already dark, so they stay unchanged | `WKPreferences`, then read it on `WKWebView` | `_setDetectsPredominantPageAppearance:`, `_predominantPageAppearance` |
| Fingerprinting protection | `WKWebpagePreferences` | `_setNetworkConnectionIntegrityPolicy:` |

The fingerprinting test combined the values 1, 64, 128 and 256. Confirm their meaning in WebKit's source before using them.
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
| Location permission per site | 27.0 | WebKit's own behavior |
| Global Privacy Control, `globalPrivacyControlEnabled` | 27.0 | Not sent |
| SwiftUI `reorderable()`, swipe actions outside lists | 27.0 | Own drag handling, or skip |
| Adaptive dark mode (private) | 27.3 | Sites keep their colors |
| `MXMetricManager` | Ends at 27.3 | Don't use it |

### Data

Pages, cookies and caches belong to WebKit: one `WKWebsiteDataStore(forIdentifier:)` per space. Plume's own data (spaces, tabs, history,
bookmarks, rules) is in SwiftData, written off the main thread. Each flow keeps its records in `Models/Data` and its store in `Models/Services`. Private windows use `WKWebsiteDataStore.nonPersistent()` and write nothing.
