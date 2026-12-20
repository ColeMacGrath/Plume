# Folder Structure

Where every file goes, and when code becomes shared.

## Overview

Code is grouped by **flow**, not by kind. A flow is one feature: its state, its data, its services and its views live together in one folder.
The owner chose this order, and it follows the way they organize their own apps. The shared checks validate flow boundaries and view placement. Keep maintenance scripts in the top-level `AgentTools` folder outside the app targets.

```
AgentTools/                     shared maintenance commands, hooks and offline tests
Plume.xcodeproj
Plume/                          the app
├── App/                        start-up, windows, menus, and what joins the flows together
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
├── General Views/              views and styles used by two or more flows
├── Utilities/                  code without interface used by two or more flows
│   └── Engine/                 the only place that touches WebKit
└── Documentation.docc/         this catalog: Essentials, and one article per flow in Flows
PlumeTests/<Flow>/              unit tests, in the same order as the app
PlumeUITests/                   UI tests, one <Flow>UITests.swift per flow
Lab/                            the tuning app. Never shipped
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

This list is a suggestion from planning. Adding, renaming or merging a flow changes this table first, and that needs the owner's yes.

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

1. Add it to the table above, with the owner's yes.
2. Write the data and the `<Flow>Model`. Then each service: protocol, real version, fake version.
3. Write `<Flow>View` and its sub views. Use the colors and sizes in `Theme`.
4. Connect it in `App`.
5. Test the model in `PlumeTests/<Flow>/`, against the fakes, and the view in `PlumeUITests/<Flow>UITests.swift`. See <doc:Testing>.
6. Write `Documentation.docc/Flows/<Flow>Flow.md`: what it does for the owner, how it works, and why. Link it from `Plume.md`.

### Chromium targets

The Swift adapter lives in Utilities/Engine. PlumeEngineService launches PlumeEngine. PlumeEngineHelper contains the subprocess entry point. CEF contains the pinned headers, wrapper and license. The runtime framework remains outside source control.
