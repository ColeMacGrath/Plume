# Folder Structure

Where every file goes, and when code becomes shared.

## Overview

Code is grouped by **flow**, not by kind. A flow is one feature: its state, its data, its services and its views live together in one folder.
The shared checks validate flow boundaries and view placement. Keep maintenance scripts in the top-level `AgentTools` folder outside the app targets.

```
AgentTools/                     shared maintenance commands, hooks and offline tests
Plume.xcodeproj                 shared targets, schemes and build settings
Lab/                            offline design previews, built separately
PlumeEngine/                    isolated browser process and engine catalog
PlumeEngineHelper/              shared Chromium subprocess entry point
PlumeEngineService/             XPC service that launches the engine
PlumeImageService/              sandboxed image service for the Mac: Service.swift starts it, Decoder.swift is shared
PlumeImageHelper/               the same decoder as a protected extension for iPhone and iPad
CEF/                            pinned headers and wrapper sources
Plume/                          the app
├── App/                        start-up, windows, menus, and what joins the flows together
│   └── Touch/                  the iPhone and iPad interface, in folders by part of the screen
├── Resources/                  icon, images, colors, text catalog
├── <Flow>/                     one folder per feature
│   ├── Models/
│   │   ├── <Flow>Model.swift   the flow's one state owner
│   │   ├── Data/               plain value types and saved records
│   │   ├── Services/           protocols to the outside, with their real versions
│   │   └── Fakes/              fake versions for tests and previews, named Fake…
│   ├── Fixtures/               sample data, only if needed
│   └── Views/
│       ├── <Flow>View.swift    the flow's root view
│       └── Sub Views/          its other views, one per file
├── General Views/              views and styles used by two or more flows, with a Touch folder for iOS
├── Utilities/                  code without interface used by two or more flows
│   └── Engine/                 the only place that touches WebKit, with a Touch folder for iOS
└── Documentation.docc/         this catalog: Essentials, and one article per flow in Flows
PlumeTests/<Flow>/              unit tests, in the same order as the app
PlumeUITests/                   UI tests, one <Flow>UITests.swift per flow
PlumeUITests/Touch/             UI tests of the iPhone and iPad interface
```

Use these names exactly, with the space in `Sub Views` and `General Views`. Quote the paths in shell commands.
Create a folder when its first file needs it. Never leave empty ones.

### The flows

| Flow | What it holds |
|---|---|
| `Browser` | The page area: address, going places, error pages, page dialogs, find, zoom, share, capture, split view |
| `Tabs` | The sidebar, open, asleep and pinned tabs, nesting, recent tabs, the overview, the archive |
| `Spaces` | Spaces, their themes and their separate data |
| `StartPage` | The shelf and the genie |
| `CommandBar` | The Command-T bar and its search |
| `SitePanel` | Trust, permissions, protection, dark mode and data for one site |
| `Library` | History and bookmarks |
| `Downloads` | Downloads and their window |
| `Extensions` | Safari extensions: turning on, permissions, buttons |
| `Peek` | Peek and its Debug mini window |
| `LinkRules` | Which space or browser opens a link |
| `SiteNotifications` | Notifications while a tab is open |
| `FloatingVideo` | Video in its own window |
| `Sync` | iCloud |
| `Settings` | Settings and shortcuts |
| `Game` | The feather game on pages that can’t load |

`App/Touch` isn’t a flow. It draws the flows above for fingers and holds no data of its own. See <doc:TouchInterface>.

Get maintainer approval before adding, renaming or merging a flow. Update this table first.

### Where does this file go?

1. Is it about one feature? Its flow.
   - Holds the feature's state: `Models/<Flow>Model.swift`.
   - Plain data: `Models/Data`. Talks to WebKit, disk, the network or the system: `Models/Services`.
   - The feature's main view: `Views/<Flow>View.swift`. Also directly in `Views`: names ending in `Root`, `Window`, `Sheet`, `Overlay` or `Commands`.
   - Any other view: `Views/Sub Views`, one view per file, the file named after the view.
2. Do two flows **already** use it? `General Views` if it draws something, `Utilities` if it doesn't. A subsystem gets its own folder inside `Utilities`.
3. Does it start the app, open windows or connect flows? `App`.

### When code becomes shared

Code stays in its flow until a second flow needs it. Then it moves, in the same step. "It might be reused" is not a reason.
Only two things are shared from the first day: the design system in `General Views/Theme.swift`, and the engine in `Utilities/Engine`.

### Adding a flow

1. Add it to the table above, after maintainer approval.
2. Write the data and the `<Flow>Model`. Then each service: protocol, real version, fake version.
3. Write `<Flow>View` and its sub views. Use the colors and sizes in `Theme`.
4. Connect it in `App`.
5. Test the model in `PlumeTests/<Flow>/`, against the fakes, and the view in `PlumeUITests/<Flow>UITests.swift`. See <doc:Testing>.
6. Write `Documentation.docc/Flows/<Flow>Flow.md`: what users can do, how it works, and why. Link it from `Plume.md`.

### Chromium targets

Use the `Plume` scheme for development. The app depends on `PlumeEngineService`, which launches `PlumeEngine` on demand through XPC. `CEFWrapper` compiles the pinned C++ wrapper. The headers, wrapper and license live in `CEF/`. The shared scheme downloads and verifies the pinned framework outside the checkout, and says so while the build waits. See <doc:Security> for isolation and signing requirements.

The helper targets share `PlumeEngineHelper/main.mm`. Each produces a separately signed bundle with the name and identifier expected by Chromium. Keep each role’s entitlements scoped to its own bundle. `PlumeSandbox` builds the small library in `Sandbox.c` that every helper links first, so Chromium’s sandbox is on before other code runs.

| Target | Role | JIT entitlement |
| --- | --- | --- |
| `PlumeEngineHelper` | General subprocesses, including utility services | No |
| `PlumeEngineHelperAlerts` | Alerts | No |
| `PlumeEngineHelperGPU` | Graphics | Yes |
| `PlumeEngineHelperRenderer` | Page rendering | Yes |

### Offline previews

The `Lab` scheme builds its own sandboxed app. `LabApp.swift` and `LabView.swift` host the preview picker. Keep Swift files directly inside `Lab/Shelf/` or `Lab/Surfaces/` with one view per file. Lab has no outgoing or incoming network entitlement. Use synthetic data and retain its independence from Plume, Chromium and browser profiles.
