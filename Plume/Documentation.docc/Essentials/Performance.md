# Performance

Performance budgets and repeatable offline workloads for Plume.

## Overview

### Split view

Only the lifted tab follows each pointer move. Visible sidebar blocks supply their bounds during a drag. The guide and the waiting document change sides only when the pointer crosses the divider. No screenshot is taken. Two visible documents remain awake. Hidden groups use the ordinary sleep checks and keep their window-local membership. A native split controls their widths independently of sidebar animation. Measure sustained divider dragging over two busy offline pages, then confirm that a background tab becomes eligible for sleep after separation.

### Overview cards

The tab grid lays out at most nine visible entries. It reuses the limited sleeping image set. For eligible live pages the visible cards share one capture at a time per window, with at most nine pending requests. Each image’s longest side is at most 360 points. A 400 millisecond dwell keeps short pointer passes from starting work. Movement changes card geometry. It never creates a web view per card. Measure interactive latency with 100 tabs, late images, cancellation and Reduce Motion before accepting this path.

### Assistant sessions

Ordinary launches never start an MCP transport. Measure executable size, idle CPU and memory before opening a page. One temporary document is active at a time. The input reader suspends on the pipe. A decision and a pending ordinary change each have a one-shot deadline. The sensitive-field check looks at up to 50,000 elements and refuses a page with more. DOM commands then visit up to 100,000 nodes, with at most 256 text parts or 24 links. On 28 December 2026 an optimized Debug build on an M3 read a page of 8,000 elements in 11 ms and one of 49,000 in 73 ms, the median of seven runs. Finding one phrase among 49,000 elements took 191 ms. This work happens in the page’s own process, so Plume’s window keeps moving. Page search has its own smaller limits, described below. Replies wait in order for the client’s pipe, away from the actor that handles a stop, and a client that leaves four megabytes unread is disconnected. Compare ordinary article recordings and confirm that closing the connection releases the process.

### Maintenance measurements

Each runtime change needs two real Instruments recordings. Use `AgentTools/plume profile before` on the current commit and `AgentTools/plume profile after` on staged changes. Match the template, action, hardware, input size, energy mode and recording length. Both recordings use isolated optimized Debug fixtures for a repeatable comparison. Verify Release-only claims separately.

Choose the metric that answers the question. Inspect main-thread stacks for work, allocations and lifetime for leaks, frame hitches for movement and launch intervals for startup. Count extra processes, wakeups, network requests and executable bytes where relevant. Profile enough repetitions to separate noise from a regression. A trace duration is the recording window. Sample counts alone cannot establish user-visible latency or battery life.

Record the numbers, workload, units, repetitions, budget and any tradeoff. No trace means the runtime change is still unverified. For tools, tests and documentation alone measure their own check time and explain why the app is unaffected. See <doc:Maintenance>.

### iPhone and iPad

Measured on 26 December 2026 with Xcode 27.3 in Release. In 12 cold starts each in the simulator, the window appeared 0.06 s after the first line of Plume’s code and the first page after 0.56 s. Building for size made no difference. A small Swift program on the Mac that allocates constantly took 39.4 ms with Enhanced Security and 39.7 ms without, and used 16 MB more at its highest point. Repeat these on a real iPhone before relying on them.

The previous tint animation was measured on 27 December 2026 in optimized Debug builds on the iPhone Air simulator. One run chooses a space, More, Reload and Copy address in 13 seconds. The figures are processor time, the average of two to four runs. Before its color was animated, Plume used 1.0 s and the simulator’s render server 1.4 s. With a color that moved as long as the glass, Plume used 1.4 s and the render server 1.0 s. A color that settles after 0.28 seconds takes 1.1 s and 1.2 s, slightly less in total than before. Memory stayed at 25 MB, and nothing ran while the bar was idle. Those simulator totals did not predict the uneven motion on iPad Air. The bar now leaves glass animation to SwiftUI. Compare opening and closing More on a physical iPad, including the return of the address. See <doc:TouchInterface#Glass-without-flashes>.

Animations use the display’s full rate. A display link runs only while something moves, and the space clouds compile their shader ahead of time.

### Long lists

Measured on 28 and 29 December 2026 in optimized Debug builds on an M3 Mac, before and after the change.

| Work | Before | After |
|---|---|---|
| Last history page with 100,000 visits | 1,407 ms | 8 ms |
| Last history page with 10,000 visits | 198 ms | 8 ms |
| Saving one visit with 100,000 visits, median of 40 | 31 ms | 15 ms |
| Closing 1,000 tabs, median of three | 360 ms | 2 to 3 ms |
| Looking up each of 1,000 tabs once | 85 ms | 0.4 ms |
| Checking the proxy rule list again for the next page, 500 rules | 7.5 ms | under 0.001 ms |

History works away from the main thread, so its earlier times made a page late without stopping the window. Progress of running downloads is read ten times a second for each. Ten of them used about 2 ms of processor time a second more than none, and nothing runs when they end or pause.

### Budgets

Measure a Release build on the test system. If a target needs to change, present the evidence and proposed budget for maintainer approval. Keep raw timings, machine details and trace files in the private task folder described in <doc:Maintenance>.

| What | Target | How |
|---|---|---|
| Launch to a usable start page | Under 0.4 s warm, about one Dock bounce | `StartPageLaunchTests`, then App Launch in Instruments |
| Switching to an open tab | Next frame, never over 100 ms | Animation Hitches, from the event to the frame |
| Command bar after Command-T | Under 50 ms | Animation Hitches, from the event to the frame |
| Anything blocking the main thread | Nothing over 100 ms. Investigate from 33 ms | `xctrace triage --style hangs` |
| Animations | No dropped frames at the display's full rate | Animation Hitches template |
| Idle, with a quiet page | Near 0% CPU from Plume itself, no repeating timers | Activity Monitor, `xctrace` |
| Asleep tabs | No web process | Count processes |
| Memory | Plume's own process stays flat after opening and closing 50 tabs | `xctrace` Allocations |

### Where each measurement begins and ends

Plume has no intervals of its own for these three. The few signposts in the code mark a private WebKit lookup and offline test events. Use the system’s events, so that two people measure the same thing.

| Journey | Begins | Ends | Recording |
|---|---|---|---|
| Launch | The system creates the process | The first frame with the search field, when the main thread is free again | `StartPageLaunchTests` uses `XCTApplicationLaunchMetric`. For the reasons behind a number, choose App Launch and let Instruments start the app |
| Switch to an open tab | The key or mouse event reaches Plume | The first frame with the other page and its row selected | Animation Hitches, attached to the running app |
| Command bar | The Command-T event reaches Plume | The first frame with the field ready for text | Animation Hitches, attached to the running app |
| Memory | After the same number of minutes at rest | The same moment in the other build | Allocations, in a recording of its own |

`AgentTools/plume profile` pauses the app right after it starts and attaches to it. That finds the right process, but the pause is part of the recording and the first instructions may be missing. Compare two such recordings with each other, never with a launch time. Don’t record memory and hitches together, because each instrument slows the other.

If a new signpost is needed, give it a fixed name. It never carries an address, a title, search words or anything about an account.

Write next to every table: the Mac or device, the system and Xcode versions, the build configuration and optimization, the fixture, the revision compared against, the number of runs with the median and the range, and what couldn’t be measured. Older tables here keep the conditions that they name.

### Start page launch

The shelf never wakes a tab to load an icon. Compare launch with zero and eight stored icons, then a large pinned session. Count actual requests on a repeat navigation, with a different path, in a second space and after clearing. Measure save latency with a full pin image budget. The ordinary space reuses up to 64 small rasters within 746,496 bytes of decoded pixels, enough for 14 full 112 × 112 RGBA icons. Thumbnail decode and pin encoding run outside the main actor. The figures below predate these changes.

Custom pins have their own window budget. Compare restoring ten losslessly compressed custom pictures with ten older 112 × 112 pictures. Check the first usable frame with thumbnails, then completion of the larger pictures. Each 192 × 192 raster has 147,456 bytes of pixels. Measure the helper’s peak memory and confirm that an unchanged sync reuses matching local pictures without decoding them again. Check a busy photograph that falls back to 112 × 112 and a full window that cannot keep another picture.

An empty ordinary window checks for an existing extension controller without opening the website store. Compare empty launches with time to the first protected document, which may now pay setup costs. Keep blocking rules in place before navigation.

Measure opening a document at launch separately from choosing a site on Start. In two isolated Time Profiler runs per case on macOS 27.3, scheduling the initial document load separately reduced the longest main run loop interval during WebKit setup from 108–116 ms to 62–63 ms. The first simulated website from Start finished in 230–259 ms compared with 236–276 ms before. These small samples check for an added delay. They measure offline completion, not network time.

An empty tab needs no web view or inactivity task. Confirm that the date updates on activation and that the shelf decodes at most eight visible icons. Compare the first launch after switching builds separately from warm launches. Use the App Launch instrument for the interval from process start to a usable page.

### Extension startup

Measure a clean profile and one with compiled rules against the same offline pages. Record time to the first protected request, time in `WKWebExtensionController.load(_:)` and peak memory across the app and web processes. Compare configurations with and without each extension. Include a case that changes the controller identifier to expose rule recompilation costs. Keep the built-in blocking rules active throughout.

### Materials and animation

Compare a plain background with a moving synthetic pattern behind the same window. Separate app work from WindowServer and GPU time. Record frame hitches during a shelf sweep, a pin opening and an interrupted return. Verify that animation work stops when the pointer leaves. Measure snapshot time and peak memory independently of rendering. Repeat with reduced motion and transparency.

macOS draws the blur behind a start page outside of Plume’s process, and only a system view can show what lies behind the window. So a Metal view can’t replace it, and the choice of the material decides the cost. ``StartBackdrop`` was compared with the regular Liquid Glass that it replaced:

| Background, 1320 × 816 points | GPU, picture moving behind | WindowServer, picture moving behind | GPU, nothing moving |
|---|---|---|---|
| Nothing | 4.4% (1.7–21.5) | 23.7% (19.4–32.6) | 0.1% (0.1–1.3) |
| Liquid Glass with the old tint | 43.5% (43.4–43.6) | 33.0% (32.7–34.8) | 0.2% (0.2–0.3) |
| ``StartBackdrop`` with ``StartShade`` | 22.0% (21.9–23.5) | 23.0% (22.9–27.0) | 0.1% (0.1–0.3) |

Medians and ranges of three rounds of 3 to 3.5 seconds each, on an M3 with macOS 27.3 and its built-in display. The GPU number is the device utilization that the graphics driver reports, for the whole Mac. A small tool drew only the background over a synthetic picture, without the clock, the shelf or a page. Compare the numbers with each other, never with another Mac. Energy wasn’t measured.

The start page itself opens as fast as the one it replaced. Ten launches of each version alternated on the same Mac, in Debug builds with optimization on and the offline fixture:

| Measure, median of 10 | Before | With the clock and the new background |
|---|---|---|
| Processor time of a launch, first 4 s | 364 ms | 366 ms |
| Processor time of the next 2 s | 2.3 ms | 2.2 ms |
| Memory | 42.6 MB | 42.7 MB |

A single recording of each had shown 26% less, only because the Mac was less busy in the second one. Alternate the versions before you trust a difference of that size.

Measure security settings as described in <doc:xcode-security-settings>.

### Rules

- Read Apple's `xctrace` skill, starting with its overview, before profiling. Read `swiftui-specialist` before any interface work.
- Nothing runs when nothing happens: no polling, no repeating timers, no endless animations. The one exception is the clock of a visible start page, which SwiftUI draws again once a minute.
- Disk, database, icon decoding and search run off the main thread, and can be cancelled.
- Views get only the values they show. Lists use stable identities.
- Resize the live page continuously only for window resizing, dragging the sidebar’s edge and the fixed sidebar button or shortcut. Leave the document untouched for a hover reveal. For other animations use an eligible snapshot, then swap the page in. Never blur over a playing video.
- Use `GlassEffectContainer` when several glass pieces are on screen: Apple recommends it for rendering speed.
- Respect Low Power Mode and the visible state of the window.
- Use the sanitizer checks in <doc:Testing> for races and memory errors. Check for leaks with Instruments when a change creates web views, windows or long tasks.
- A claim needs a number: what was measured, how, how many runs, and the result before and after.

### Sidebar movement

A fixed sidebar toggle changes the WebKit layout viewport inside a stationary host. Moving the host’s origin before WebKit had painted the new width made the title move backwards. ``SidebarViewport`` groups nearby values into at most 12 changes over the 248-point slide. No separate clock or screenshot is needed. Hover leaves the viewport unchanged.

A drag of the sidebar’s edge arrives in whole points and stops at the same limits as the panel. ``SidebarWidth`` holds the moving width apart from ``SidebarPresentation``. Only ``SidebarColumn``, ``SidebarFrame``, ``SidebarContentWidth`` and ``SidebarEdge`` read it, so the window’s other views stay still until the size changes. The choice is saved when the drag ends. Measure a drag over the dense article as window resizing, against the same budget.

Toggle the sidebar repeatedly on the same offline article, first with a simple layout and then with thousands of decorative tiles. Compare the layout viewport and scroll position throughout the transition. Inspect view construction and layer commits when the header reattaches. Report the overlay separately because it leaves the document width unchanged.

### Pinch gestures

Use two offline tabs to measure the transition into the overview. Compare the first inward motion on an unzoomed page with the same gesture on a zoomed page. Check cancellation, frame delivery and retained page views after dismissal. Verify physical trackpad input separately from automated gesture tests.

### Windows and page startup

Keep one ordinary window open. Open and close 50 temporary windows in succession using the same offline article. Confirm that focus returns to the original window and record live views, web processes and footprint after settling. Separate synchronous configuration and page creation from the time spent waiting for the first rendered frame.

### Address entry and tab restoration

Time address parsing separately from suggestions, navigation and rendering. Include valid, invalid and long input. Restore a synthetic session with many saved destinations and check which tabs create pages. Switch repeatedly between two loaded articles, measuring from selection to presentation. Verify both the visible document and keyboard focus.

### Resizing and switching spaces

Resize an offline article with a dense layout and compare native layout time with frame delivery. Create multiple spaces and check that only selected spaces activate their website stores. Record synchronous work on first use and on returning to a warm space. Investigate outliers even if the median meets the budget.

### Searching the library

Populate a disposable encrypted library with 100,000 synthetic visits. Query rare, common and absent terms near both ends of the history. Measure the first search after reopening the store, warm searches and cancellation when input changes. Track peak memory and distinguish database time from decoding, filtering and rendering.

### Hardened browsing

Measure a saved JavaScript-heavy document with normal and hardened process settings. Include time to content, CPU, process memory and changes of origin. Hardened mode disables just-in-time compilation. No budget is set yet, because the result depends mostly on the page. It starts on for private browsing. Measure ordinary browsing separately with each default in <doc:SettingsFlow>.

### Local page search

Debounce typing for 160 milliseconds and limit each search to four concurrent evaluations on loaded pages. Each scan stops after 8,192 visited nodes or 262,144 UTF-16 units. Cancellation stops new work and discards late results. Already dispatched WebKit calls can finish. The recent switcher builds at most five cards. Each may ask for one temporary picture under the same limits as All Tabs.

### Tab alerts

A watched document remains awake. An isolated title observer has no timer or page-wide scan. Only its bounded prefix is parsed. The active count is visible during the choice and a bell marks watched tabs. Verify scheduling and memory under title mutation floods before using real sites.

### Release measurements

Use the installed arm64 Release build and an isolated test profile. Record build, OS, refresh rate, power mode and thermal conditions. Label the first launch separately. Keep all five warm samples, the median and the full range per condition. Retain misses. Record Debug and Release results separately.

| Sequence | Record each time |
|---|---|
| Start with an empty window, then with 30 saved destinations | Process to usable start page, first new page, first restored page, cold and warm separately |
| Switch two loaded tabs and invoke Command-T | Input to presented frame, longest main-thread interval, all stalls over 33 ms |
| Toggle the sidebar, open a pin, use the shelf, overview and a permission card | Frame hitches, CPU and GPU at native refresh rate with normal and reduced effects |
| Search 100,000 encrypted visits and 30 loaded offline pages | Rare, frequent and absent matches, query latency separately from debounce and display |
| Leave one quiet page untouched, sleep the other tabs, then close 50 tabs | Idle CPU, wakeups, live views, WebKit process counts, steady and peak footprint |
| Drag a split divider, switch spaces and use 100 overview cards | Layout and main-thread time, retained views, cancellation and memory after dismissal |
| Load saved script-heavy content and vary title updates | Time to content, process growth, alerts, scheduling and origin changes under each supported protection |
| Compare an hour in each browser on battery | Percentage points consumed, energy and thermal changes for each paired run |

For battery trials use separate clean profiles and the same offline documents in Safari and Plume. Alternate browser order across five pairs. Start at comparable charge and temperature with identical brightness, refresh rate and networking. Repeat a ten-minute sequence six times per hour. Read for four minutes, scroll for two, switch among five pages for one and idle for three. Keep unrelated apps and extensions constant. Report interrupted trials separately. Never retire a protection to improve a result.

### Question surfaces

The shape uses one path and system glass, with no page snapshot, display link or repeating timer. The document keeps the resting rectangle for a 120 ms empty return during its existing 180 ms input shield. Profile this alongside the sidebar, shelf, genie and grid. Compare an immediate presentation with a long host, a busy backdrop and a stationary open card. Measure before drawing conclusions.

### Optional iCloud sync

Only enabled <doc:SyncFlow> schedules a comparison after changes or activation. Keep encoding, validation and reconciliation off the main actor. Measure merging 1,000 synthetic bookmarks separately from CloudKit latency.

### The feather game

<doc:GameFlow> may cost nothing until someone opens it, and nothing after it closes. It has no timer. The system’s display link draws only while a round runs or ends, and stops when the game is paused, covered or closed.

Measured on 2026-12-29 on an M3 with macOS 27.3, in a Debug build with optimization on and the offline fixtures. Ten launches with and without the game alternated.

| Measure | Without the game | With the game |
|---|---|---|
| Processor time of a launch, median of 10 | 420 ms | 420 ms |
| Memory on the start page, median of 10 | 45.2 MB | 45.3 MB |
| Program on iPhone, Release without symbols | 11.86 MB | 12.43 MB |
| Shaders on iPhone | 11 KB | 61 KB |

| The offline page | Processor | Memory |
|---|---|---|
| Before the game opens | 0.1% | 47 MB |
| While playing, with a flock of several hundred | 6 to 8% | 150 to 154 MB |
| 25 seconds after it closes | 0% | 55 MB |

After closing, none of the game’s objects remain. The rest of the memory belongs to the system’s graphics frameworks, which stay loaded. These figures leave out the GPU. A change to the game repeats all three moments.

### Release checks

A configured release checks on launch and activation at most once every six hours per process. Opening About or choosing Check for Updates can check sooner. They share one job. Progress crosses to the main actor only at whole percentages and keeps at most one pending value. No repeating timer or always-running helper is needed. Use the start fixture for baseline overhead and separately measure signed downloads and quit on a disposable installation. Hash files in 1 MiB blocks. The small signed feed may use a hotspot or mobile network. The app itself waits for another connection unless the running build has a serious security problem. Nothing uses Low Data Mode connections.

### Adapting pages to Dark Mode

WebKit’s color adaptation is off by default because of its cost. On an M1 Max with macOS 27.3, a bare web view in dark appearance scored 38.8 in Speedometer 3.1 without it and 31.5 with it, three alternating runs each. In four alternating runs per site, 300 frames of scrolling took 81% more page CPU time on a long Wikipedia article and 11% to 14% more on two news sites. A GitHub page with its own dark design showed no difference, and load times didn’t change clearly. Repeat this comparison with a new macOS before changing the default.

### Comparison with Brave and Safari

Measured on 2026-12-23 on an M1 Max with macOS 27.3.1, on power, in Dark Mode with page color adaptation off. Every browser had a page area of 1,070 × 815 points and an empty profile, and the order changed between rounds. Plume was a Debug build with optimization on. Brave was 159.1.101.67 with its default protections. Safari 27.3.1 ran in the isolated window of `safaridriver`, which may add processes of its own.

| Measure | Plume, WebKit | Safari | Plume, Chromium | Brave |
|---|---|---|---|---|
| Speedometer 3.1, average of 4 | 41.5 | 41.1 | 36.5 | 41.2 |
| JetStream 3, average of 2 | 332.1 | 331.0 | 298.7 | 308.9 |
| MotionMark 1.3.1, average of 2 | 8,385 | 7,758 | 5,892 | 6,950 |
| Memory during Speedometer, average of 4 | 491 MB | 671 MB | 1,033 MB | 1,143 MB |
| Memory, Wikipedia page, median of 3 | 188 MB | 450 MB | 418 MB | 276 MB |
| Memory, news front page, median of 3 | 269 MB | 540 MB | 479 MB | 405 MB |
| Memory, GitHub page, median of 3 | 276 MB | 520 MB | 423 MB | 391 MB |
| Processor power, one small moving mark, median of 3 | 11 mW | 25 mW | 46 mW | 18 mW |
| Processor power, 640 × 360 moving picture, median of 3 | 13 mW | 24 mW | 76 mW | 17 mW |
| Processor power, continuous scrolling, median of 3 | 13 mW | 17 mW | 63 mW | 11 mW |

Chromium in Plume is slower than Brave in all three tests and needs more memory and power for a page. Battery life hasn’t been measured.

### Earlier figures from Chromium changes

These came from 2026-12-21 and 2026-12-22. Brave’s Speedometer and MotionMark scores here were too low: the same version scored 41.3 on 2026-12-23 at the same page size. Use the table above to compare browsers, and this one only for the effect of changes to Chromium in Plume.

Measured on 2026-12-21 on an M1 Max with macOS 27.3, on power, in Dark Mode with page color adaptation off. Both used empty profiles. Plume was a Debug build with optimization on, and Brave was the installed 159.1.101.67 with its default protections. Page areas differed: 1,066 × 812 points in Plume and 1,320 × 763 in Brave.

| Measure | Plume, WebKit | Plume, Chromium | Brave |
|---|---|---|---|
| Speedometer 3.1, two runs each | 40.3, 40.9 | 35.4, 35.5 | 33.5, 33.7 |
| Memory during Speedometer | 353 and 380 MB | 1,101 and 1,027 MB | 1,178 and 1,176 MB |
| Processor power, one small moving mark | 11 mW | 107 mW, then 48 and 47 mW | 25 mW |
| Processor power, 640 × 360 moving picture | 17 mW | 85 mW, then 77 and 78 mW | 29 mW |
| Processor power, continuous scrolling | 11 mW | 81 mW, then 64 and 60 mW | 20 mW |
| JetStream 3, on 2026-12-22 | 327.55, 332.04 | 296.65, 297.51 | 311.84, 313.09, 311.14 |
| MotionMark 1.3.1, on 2026-12-22 | 7,259, 7,066 | 5,758, 5,682 | 4,253, 3,786 |
| Memory, Wikipedia page, median of 3 | Not measured | 355 MB | 296 MB |
| Memory, news front page, median of 3 | Not measured | 410 MB | 358 MB |
| Memory, GitHub page, median of 3 | Not measured | 415 MB | 395 MB |

Brave reported an uncertainty of about 30% for its MotionMark scores. The page memory figures are after Chromium’s processes began sharing the framework’s memory, which lowered the three pages from 490, 507 and 512 MB.

The later Chromium figures are after `FrameRing` began copying only what changed. That alone left scrolling at 78 mW, because it changes most of the frame. On 2026-12-22 `FrameRing` also began keeping Metal’s view of its own three surfaces instead of making one for every frame. In two more 12-second readings each, continuous scrolling went from 83 and 84 mW to 64 and 60 mW, and the moving picture from 83 and 80 mW to 77 and 78 mW. Both stayed at 60 frames per second. Each power figure is one 12-second reading at 60 frames per second, summed over each app’s own processes. It leaves out the GPU and the system’s window server. Chromium in Plume still needs more power than Brave while a page moves, because each frame passes through an extra copy.
