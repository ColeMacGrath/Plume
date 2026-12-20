# Performance

What "top tier" means here, in numbers, and how to measure it.

## Overview

### Split view

Only the lifted tab follows each pointer move. Visible sidebar blocks supply their bounds during a drag. The guide and the waiting document change sides only when the pointer crosses the divider. No screenshot is taken. Two visible documents remain awake. Hidden groups use the ordinary sleep checks and keep their window-local membership. A native split controls their widths independently of sidebar animation. Measure sustained divider dragging over two busy offline pages, then confirm that a background tab becomes eligible for sleep after separation.

### Overview cards

The tab grid lays out at most nine visible entries. It reuses the limited sleeping image set. For eligible live pages the visible cards share one capture at a time per window, with at most nine pending requests. Each image’s longest side is at most 360 points. A 400 millisecond dwell keeps short pointer passes from starting work. Movement changes card geometry. It never creates a web view per card. Measure interactive latency with 100 tabs, late images, cancellation and Reduce Motion before accepting this path.

### Assistant sessions

Ordinary launches never start an MCP transport. Measure executable growth separately from idle cost. In an isolated assistant process, check idle wakeups and memory before approving anything. One approval can start one document. The only review timeout is a cancellable one-shot task. Extraction samples at most 8,192 nodes after the sensitive-field check and stops at 256 text parts or 24 links. Compare ordinary article recordings and check that ending a session releases the process.

### Maintenance measurements

Each runtime change needs two real Instruments recordings. Use `AgentTools/plume profile before` on the current commit and `AgentTools/plume profile after` on staged changes. Match the template, action, hardware, input size, energy mode and recording length. Both recordings use isolated optimized Debug fixtures for a repeatable comparison. Verify Release-only claims separately.

Choose the metric that answers the question. Inspect main-thread stacks for work, allocations and lifetime for leaks, frame hitches for movement and launch intervals for startup. Count extra processes, wakeups, network requests and executable bytes where relevant. Profile enough repetitions to separate noise from a regression. A trace duration is the recording window. Sample counts alone cannot establish user-visible latency or battery life.

Record the numbers, workload, units, repetitions, budget and any tradeoff. No trace means the runtime change is still unverified. For tools, tests and documentation alone measure their own check time and explain why the app is unaffected. See <doc:Maintenance>.

### Budgets

These targets guide new work. Historical results below give context.
If a target proves wrong, show the owner the measurement and propose a new one. Measure a Release build on the owner's Mac.

| What | Target | How |
|---|---|---|
| Launch to a usable start page | Under 0.4 s warm, about one Dock bounce | `os_signpost` interval, `xctrace` App Launch |
| Switching to an open tab | Next frame, never over 100 ms | Signpost interval |
| Command bar after Command-T | Under 50 ms | Signpost interval |
| Anything blocking the main thread | Nothing over 100 ms. Investigate from 33 ms | `xctrace triage --style hangs` |
| Animations | No dropped frames at the display's full rate | Animation Hitches template |
| Idle, with a quiet page | Near 0% CPU from Plume itself, no repeating timers | Activity Monitor, `xctrace` |
| Asleep tabs | No web process | Count processes |
| Memory | Plume's own process stays flat after opening and closing 50 tabs | `xctrace` Allocations |

### Start page launch

The shelf never wakes a tab to load an icon. Compare launch with zero and eight stored icons, then a large pinned session. Count actual requests on a repeat navigation, with a different path, in a second space and after clearing. Measure save latency with a full pin image budget. The ordinary space reuses up to 64 small rasters. Thumbnail decode and pin encoding run outside the main actor. The figures below predate these changes.

An empty ordinary window checks for an existing extension controller without opening the website store. Compare empty launches with time to the first protected document, which may now pay setup costs. Keep blocking rules in place before navigation.

A blank tab needs no web view or inactivity task. It updates the date when the system announces a day change and computes geometry for at most eight icons at once. With an isolated Release profile on 18 December 2026, three warm App Launch traces took 324, 348 and 372 ms from process initialization to foreground. The first launch after changing builds took 564 ms. The Debug UI test measures a different interval under automation and cannot decide the Release target.

Those figures predate the softened background. A separate Lab comparison with a moving window behind showed median WindowServer GPU time of 78 ms per second for tint alone and 131 for full-window SwiftUI Clear Liquid Glass. Three samples per style had overlapping ranges. Other windows contribute to this measurement. Repeat with the final material and live shelf before drawing conclusions about its cost.

### Measured so far

All on an M1 Max with macOS 27.3, from a Release build with every protection on. The Mac's screen was unlocked unless the row says otherwise.

| Date | What | Result | How |
|---|---|---|---|
| 16 December 2026 | Launch of the empty app | 270 ms, from 256 to 290 ms. That meets the target for an empty app | `xctrace` App Launch, from the start of the process until it runs in the foreground, 12 runs after one that isn't counted |
| 16 December 2026 | The same launch, without Instruments | 278 ms, middle half 266 to 287 ms | Asking macOS to open it until the window is on screen, 16 runs |
| 16 December 2026 | Idle, window untouched | No processor time at all from 30 to 130 seconds after launch, and no wake-ups from idle | `proc_pid_rusage`, 2 runs |
| 16 December 2026 | Memory | 20 MB after launch, 37 MB from about 30 seconds on | Physical footprint, 16 runs for the first number and 2 for the second |
| 16 December 2026 | Launch with the app icon added | 265 ms, from 252 to 278 ms. Without the icon, in the same session: 265 ms, from 255 to 273 ms | `xctrace` App Launch, 12 runs each after one that isn't counted |
| 16 December 2026 | Size of the app on disk | 2.3 MB. The icon is 2 MB of it | `du` |
| 16 December 2026 | Page load of a busy news page, in `Lab` | With both extensions 2.03 s, middle half 1.94 to 2.35, range 1.51 to 2.64. Without: 2.02 s, 1.97 to 2.17, range 1.58 to 2.77. No difference. The page loads 71 to 74 things from 7 servers instead of 75 to 78 from 10 or 11 | Median of 15 loads each: 3 launches of 6 in turns, without the first of each launch, looking at the page 4 s after it finished. All website data is emptied before every load |
| 16 December 2026 | Starting both extensions, in `Lab` | 4.7 to 5.0 s of processor time in the background, finished after 3 s. Without extensions the whole launch takes 0.3 s | `proc_pid_rusage` of the app's own process with a quiet page open, 3 launches each |
| 16 December 2026 | Memory with both extensions, in `Lab` | The app: peak 474 MB, 81 MB after 30 s, 74 to 80 MB after 45 s, against 48 MB without them. WebKit's processes: 71 MB after 30 s, 44 to 58 MB after 45 s, against 41 to 42 MB without them | Physical footprint, the same launches and one more each |
| 16 December 2026 | The same, at WebKit's own extension address | 26 to 27 s of processor time, busy for over 20 s. The app peaks at 957 to 992 MB and is still at 250 to 254 MB after 30 s | The same way, 4 launches |
| 16 December 2026 | From asking macOS to open `Lab` until blocking works | 2.5 to 2.8 s. When the lists have to be compiled: 6.9 to 7.0 s | Asking for a blocked address until it fails while a harmless one still arrives, at least 5 launches each. For the second number the extension controller gets a new identifier. Everything else stays, so it isn't a true first launch |
| 16 December 2026 | Longest pause of the main thread while extensions start, in `Lab` | 31 to 53 ms, and 43 to 49 ms with a new controller identifier. Two longer ones were seen with earlier versions of `Lab`: 120 ms the first time it ever ran, and 155 ms in one of 10 launches with a new identifier | A 4 ms beat on the main actor, 24 launches of which 8 had a new identifier |
| 16 December 2026 | The genie, in `Lab`, at 60 frames a second | At the design's size: 6 frames late in 41 flights. Filling a 5K display: 2 late in 42. Each by one frame, about 31 in a flight. Graphics chip 0.9 to 1.0 and 2.7 ms a frame on average, the app 3 to 4 ms | `xctrace` Animation Hitches, 3 recordings of 14 s each, counting only frames in which the sheet moves |
| 16 December 2026 | Picture of a page, in `Lab` | 3 to 12 ms for 2144 by 1632 pixels, 8 to 16 ms for 4624 by 2618 | `takeSnapshot(configuration:)` until the image is there |
| 16 December 2026 | Memory of `Lab` with the genie | Peak 414 MB in flight, 149 MB 12 s later. 0.3% of a processor core at rest | `footprint` and `top` |
| 16 December 2026 | Surfaces at rest, in `Lab`: macOS's window server, graphics chip | Median 0.1 ms per second for every surface, also a solid one. Tint only: 1.2 | `xctrace` Metal System Trace, 3 rounds of about 3 s each, Release build, 1320 by 816 points, a still window behind that fills the screen |
| 16 December 2026 | Surfaces with a window moving behind, 60 times a second: window server, graphics chip | Median (lowest to highest) in ms per second. Solid 0.1 (0.1 to 16). `NSVisualEffectView` 22 to 32 (21 to 46). SwiftUI materials 24 and 33 (23 to 35). Regular Liquid Glass 42 (29 to 80). Tint only 49 (23 to 49). Clear Liquid Glass 69 and 77 (28 to 77) | The same, while a window of 520 by 520 points moves |
| 16 December 2026 | Surfaces: `Lab` itself | Graphics chip 0, at most 0.4 ms of processor time per second, 20 to 21 MB | The same runs, `proc_pid_rusage` |
| 16 December 2026 | Shelf magnification during fast sweep, in `Lab`, at 60 frames a second | 4 late frames in 1,725 frames across 3 runs (1, 2, and 1), each by 16.68 ms (excluding launch). App client updates averaged 4.40 to 4.77 ms per frame | `xctrace` Animation Hitches, 3 recordings of 10 s each, Release build, 1320 by 816 points, `-lab-sweep 10` (1 Hz back-and-forth sweeps, two full-width passes per second) |
| 16 December 2026 | Shelf SwiftUI view body updates during fast sweep, in `Lab` | Before making `motion` `@ObservationIgnored`: `ShelfIcons` ran 1,010 updates (max 4.84 ms, downstream 158.50 ms). After: 339 updates (~60 fps, max 0.37 ms, downstream 57.06 ms — 64% less). Zero updates to `LabView`, `ShelfView`, `ShelfStage`, `GenieBackdrop`, `GenieStartHeader`, `ShelfControls`, `GenieSlider`, `ShelfIcon`, or `GenieIcon` | `xctrace` SwiftUI template, 6 s recording, Release build, `-lab-sweep 5` |
| 16 December 2026 | Shelf at rest after pointer leaves, in `Lab` | 2.63 to 3.50 ms CPU over 10 s (0.026% to 0.035% of one core), 0 to 1 idle wake-up, 49.9 to 50.1 MB flat memory | `proc_pid_rusage`, 2 runs, measured for 10 s starting 3 s after `-lab-sweep 2` finished |
| 17 December 2026 | Lab shelf with the 70-point peak | After a 183.48 ms launch hitch, 2 of 574 frames were late by 16.68 ms. App updates averaged 5.31 ms. The two late frames took 4.66 and 5.13 ms in the app. The zero-late-frame target remains open. | `xctrace` Animation Hitches, one 10 s recording of Release at 1320 by 816 points with `-lab-sweep 10` |
| 17 December 2026 | SwiftUI updates with the 70-point peak | The icon row updated 329 times, taking at most 0.72 ms per update. From 2.0 to 5.9 s only the icon row and its label updated. | `xctrace` SwiftUI, one 6 s recording of Release with `-lab-sweep 5` |
| 16 December 2026 | Private WebKit switch capability probe (`PrivateWebKit`) | One lookup per launch, 0.28 to 1.66 ms. Start time 996 to 1,059 ms after the app reached the foreground | `xctrace` App Launch and the local `WebKit capability lookup` signpost, five warm signed Release launches |
| 16 December 2026 | Launch of the empty app with the deferred private switch probe | Warm median 393 ms (382 to 403 ms). Two launches were just over 400 ms | App Lifecycle, from process initialization to foreground in the same five traces. An earlier trial with an immediate request gave medians of 390 ms with the request and 368 ms without, with overlapping ranges |

**Surfaces.** Idle medians were low, but one solid run reached 39.19 ms/s. With movement behind the window, the highest median was 76.57 ms/s. The moving translucent samples varied by up to a factor of three across runs. The solid baseline ranged from 0.06 to 15.98 ms/s in motion. Other windows may contribute to WindowServer activity, so compare only large differences. Each empty surface filled the window. The cost of a 248-point sidebar alone remains unknown.

The genie's target is no late frame, and it isn't fully met. It was only measured at 60 frames a second, so a faster display still has to be. In an earlier set of recordings the app needed at most 7 ms in the late frames and the graphics chip at most 7, but macOS's render server
needed 7 to 17 ms instead of its usual 4 to 5. Nothing in `Lab` was slow right then, so step 3.5 measures again before changing anything. About one more frame is late each time the sheet appears, lands or leaves. The sheet stands still then, so it can't be seen. The first frame is the expensive
one, with 13 ms in the app and 12 ms in the render server, for a layer as large as the page and the picture copied into it. That is why the sheet is ready 50 ms before it moves.

`xctrace` App Launch is the one that judges the launch target. The other one compares versions of the app, because it is quick to repeat.

The 17 MB that appear once, between 10 and 30 seconds after launch, aren't a leak. They stay flat afterwards, they also appear with every protection off,
and the number of live objects doesn't grow. Most likely they are the picture AppKit takes of the window to restore it later: Apple's `malloc_history` shows AppKit
taking one, and a window this size needs about that much. <doc:Security> says what that means for private windows.

The first launch after another version of Plume ran is about 110 ms slower and never counts. Measure one version several times in a row: an earlier
Instruments run switched versions each time and showed 400 ms.

Extensions are the heaviest thing Plume will start, and uBlock Origin Lite causes nearly all of it: with only SponsorBlock the app used 0.4 s of processor time
instead of 0.3, and 55 MB instead of 48 (3 launches). WebKit reads and translates uBlock's lists at every launch to see whether they changed, and compiles them
only when they did. <doc:Architecture> says how to keep it that way.

The page load row says that the extensions don't slow this page down. It doesn't say how much uBlock can save: that depends on the page, and some networks stop ad
servers by themselves before a browser asks. Step 5.1 compares on more than one kind of page.

The pause is over the line for investigating, and twice it was over the limit. `WKWebExtensionController.load(_:)` isn't asynchronous: when WebKit starts the extension's
background page inside it, the call holds the main thread for 35 to 50 ms. With a new address it returns in 4 to 6 ms and the same work follows right after. A sample shows
WebKit spending most of it on listing the fonts installed on the Mac, which it does once for every separate group of web processes (`WebProcessPool`). Web views that
share one group pay once. WebKit manages this automatically. The SDK deprecated `processPool` in macOS 12 because multiple pools no longer have an effect. Check for the two pauses again when extensions join the browser.

The cost of Apple's Enhanced Security was measured on its own: see <doc:xcode-security-settings>.

### Rules

- Read Apple's `xctrace` skill, starting with its overview, before profiling. Read `swiftui-specialist` before any interface work.
- Nothing runs when nothing happens: no polling, no repeating timers, no endless animations.
- Disk, database, icon decoding and search run off the main thread, and can be cancelled.
- Views get only the values they show. Lists use stable identities.
- Resize the live page continuously only for window resizing and the fixed sidebar button or shortcut. Leave the document untouched for a hover reveal. For other animations use an eligible snapshot, then swap the page in. Never blur over a playing video.
- Use `GlassEffectContainer` when several glass pieces are on screen: Apple recommends it for rendering speed.
- Respect Low Power Mode and the visible state of the window.
- Use the sanitizer checks in <doc:Testing> for races and memory errors. Check for leaks with Instruments when a change creates web views, windows or long tasks.
- A claim needs a number: what was measured, how, how many runs, and the result before and after.

### Sidebar movement

A fixed sidebar toggle changes the WebKit layout viewport inside a stationary host. Moving the host’s origin before WebKit had painted the new width made the title move backwards. ``SidebarViewport`` groups nearby values into at most 12 changes over the 248-point slide. No separate clock or screenshot is needed. Hover leaves the viewport unchanged.

On 17 December 2026 an optimized arm64 window displayed the offline article with 8,000 decorative tiles and the ordinary script policy. Two runs per variant each alternated hiding and showing 12 times, 600 ms apart. The table gives process CPU milliseconds per toggle from the cumulative CPU counters, sampled at the boundaries of each run. The host contains the browser and the viewport modifier but omits the sidebar controls. These times exclude the GPU and window server.

| Layout | Host CPU | Web content CPU | Width changes |
| --- | --- | --- | --- |
| Single resize with picture and fade | 71–78 | 68–75 | 1 |
| Live frame with a spring | 49–50 | 412–413 | 24 |
| Live viewport with grouped widths | 37–39 | 273–275 | 12 |

The grouped version used about 32% less combined CPU than resizing the frame directly. Live layout still costs more than one resize. On a complex site, WebKit may skip paints. In separate samples of four toggles per run, hover produced zero width changes. Over two idle seconds the grouped version used 10 ms of host CPU and 0–10 ms of web content CPU, at 10 ms counter resolution. These are measurements of a single workload, not frame timings or power readings.

In a separate comparison with the same article and no decorative tiles, two runs of 12 toggles each used 92–96 ms of combined CPU per toggle for grouped live layout and 123–137 ms for the picture and fade. Compare the variants within each workload. Machine conditions differed between the two comparisons.

An optimized arm64 harness reattached the same header 500 times. Rebuilding its controls created 1,503 buttons, took a median 2.33 ms per cycle and left the buttons overlapping. Keeping the same three buttons took 0.40 ms median and 0.67 ms at the 95th percentile. The custom layout ran zero additional times across those cycles and a separate idle second. AppKit can still lay out the row when its size changes.

### Pinch replay

On macOS 27.3, five first changes in Release Lab with `-lab-experiment pinch -lab-pinch-replay YES` took 0.29 to 3.38 microseconds each. The first inward change of −0.04 set opacity to 0.909 every time. Cancellation restored 1.0. This measures the handler with a continuous clock on the visible notes page. It excludes event delivery, drawing and the physical display.

The Leaks recording used the same arguments plus `-lab-pinch-release YES` to return to the picker after ten seconds. In a separate run with those options, `heap` counted two web views of the experiment's subclass and one stage before leaving, then zero of each. The `leaks` tool reported zero leaked bytes after leaving.

### One offline page per window

A signed Release run on 16 December 2026 kept one window open while opening 50 more in turn. Each time, keyboard automation waited for the article heading before closing the extra window. The app's physical footprint was 41 MB before the first extra window and 42, 39, 43, 40 and 35 MB after each ten. It settled at 34 MB after closing the original window too. These are samples from `footprint`, excluding WebKit processes.

The system count of ordinary WebContent processes went from zero to one, rose to two during loads and returned to zero after the last close. A separate Debug test overlapped briefly, so the system count cannot attribute every process to this run. The final heap contained no web view, page owner or browser model. Apple's `leaks` reported zero leaked bytes. A separate attempt to record Allocations stalled during automation and supplied no usable allocation history.

### Starting the offline page

On 17 December 2026 a temporary Release probe measured synchronous work on the main actor with a continuous clock. The first open took 53 to 56 ms in three launches. Ten more opens in each process took 26 to 50 ms each. These exceed the 33 ms investigation threshold. In the instrumented breakdown the first configuration, store and web view took 25 ms together and the rest took 29 ms. Subsequent construction took 3 to 11 ms. Most of the time went into starting the load after construction.

These numbers exclude waiting for the article to render. Each repeat used a fresh in-memory store. Creating a page during an animation would risk a hitch. Keep existing views when switching and remeasure when pages share a space's store.

### Submitting an address

An optimized Swift build timed 500 submissions per input with a continuous clock. Median parsing took 17–27 microseconds for a short host, an address with a query, an international host and a two-word search. Two 8192-byte inputs that grew beyond the limit during encoding took about 2 milliseconds each at the median. These measurements exclude rendering and navigation. No parsing runs on each keystroke.

### Restoring tabs

An optimized offline harness opened a fresh local database connection, restored the selected tab and waited for the article to finish in WebKit. Six fresh processes per size took a median of 181 ms for one tab and 173 ms for 100. The slowest 100-tab run took 289 ms. Both sizes created one page. This interval excludes database seeding and window drawing. A separate model-only test switched between two live fake pages 1,000 times in a median of 2.6 microseconds per switch. It excludes display time.

An optimized SwiftUI window alternated between two loaded WebKit articles 100 times. From selection through layout, a display request and verification that the new view replaced the old one, the median was 9.34 ms, the 95th percentile 9.73 ms and the maximum 9.95 ms. This does not measure physical frame presentation.

### Resizing a document

On 17 December 2026 an optimized arm64 harness loaded the offline shoreline article with 8,000 tiles. Five runs each resized an offscreen browser view 60 times. Median native layout times ranged from 0.87 to 0.97 ms and 95th percentiles from 5.43 to 8.18 ms. The same web view stayed mounted. Displaying the first website question through layout and a blocked hit test took 20.23 to 21.73 ms. These measurements exclude asynchronous drawing by WebKit and frame presentation on the display.

### Opening a space

An offline test created 100 profile wrappers and found only the selected identifier registered in WebKit. A separate optimized harness on 17 December 2026 timed page creation through the return of the native view, excluding rendering. The first in-memory view took 106 ms. After one warmup pair, ten pairs had medians of 26.3 ms for a fresh session and 26.8 ms for another view in the same session. Reusing a store still incurs view creation cost. Keep creation out of animations.

The 106 ms sample exceeded the 100 ms main-thread target. A follow-up used a development-signed Release probe with a separate sandbox and the same offline page. It timed the synchronous first open in each fresh process and then checked that the page finished. The first validation took 82 ms. Ten alternating pairs took a median 68.9 ms with a fresh named profile (62.0 to 74.1 ms) and 67.6 ms in memory (62.1 to 72.7 ms). For named profiles, assigning the store took a median 0.15 ms, constructing and registering the view 33.3 ms and starting the load 32.5 ms. View construction and load startup accounted for most of the work. The original outlier remains unexplained. Recheck cold starts in the final app.

### Searching the library

On 17 December 2026 an optimized standalone arm64 harness saved 100,000 synthetic visits to a temporary database in 100 batches. The first query near the oldest record took 21.96 ms with a fresh storage actor and normal filesystem caches. Across 11 searches per term, the median was 19.19 ms near the oldest record, 16.59 ms for a miss and 4.14 ms for 20 common matches. These timings include validation of returned blocks and exclude drawing the results.

With encrypted blocks and up to 512 short text entries per block, the same workload on 17 December 2026 took 24.90 ms for the first search near the oldest record. Medians across 11 runs were 22.78 ms near the oldest record, 17.05 ms for a miss, 5.51 ms for 20 common matches and 29.00 ms for a mixed-case query. Adding a single visit took 24.66 ms compared with 90.78 ms before optimizing authenticated identifier checks and block size. This optimized arm64 harness used a temporary database and an in-memory random key. It excludes Keychain access. The first search used a new storage actor without purging the filesystem cache.

### Hardened browsing

Measure a saved JavaScript-heavy document with normal and hardened process settings. Include time to content, CPU, process memory and changes of origin. Hardened mode disables just-in-time compilation. Measurements for Plume are pending.

### Local page search

Debounce typing for 160 milliseconds and limit each search to four concurrent evaluations on loaded pages. Each scan stops after 8,192 visited nodes or 262,144 UTF-16 units. Cancellation stops new work and discards late results. Already dispatched WebKit calls can finish. The recent switcher builds at most five cards and never captures a new picture.

### Tab alerts

A watched document remains awake. An isolated title observer has no timer or page-wide scan. Only its bounded prefix is parsed. The active count is visible during the choice and a bell marks watched tabs. Verify scheduling and memory under title mutation floods before using real sites.

### Final measurement protocol

Use the installed arm64 Release build and an isolated test profile. Record build, OS, refresh rate, power mode and thermal conditions. Label the first launch separately. Keep all five warm samples, the median and the full range per condition. Retain misses. Never substitute a Debug result or earlier prototype for a missing Release number.

| Sequence | Record each time | Current Release baseline |
|---|---|---|
| Start with an empty window, then with 30 saved destinations | Process to usable start page, first new page, first restored page, cold and warm separately | Pending |
| Switch two loaded tabs and invoke Command-T | Input to presented frame, longest main-thread interval, all stalls over 33 ms | Pending |
| Toggle the sidebar, open a pin, use the shelf, overview and a permission card | Frame hitches, CPU and GPU at native refresh rate with normal and reduced effects | Pending |
| Search 100,000 encrypted visits and 30 loaded offline pages | Rare, frequent and absent matches, query latency separately from debounce and display | Pending |
| Leave one quiet page untouched, sleep the other tabs, then close 50 tabs | Idle CPU, wakeups, live views, WebKit process counts, steady and peak footprint | Pending |
| Drag a split divider, switch spaces and use 100 overview cards | Layout and main-thread time, retained views, cancellation and memory after dismissal | Pending |
| Load saved script-heavy content and vary title updates | Time to content, process growth, alerts, scheduling and origin changes under each supported protection | Pending |
| Compare an hour in each browser on battery | Percentage points consumed, energy and thermal changes for each paired run | Pending |

For battery trials use separate clean profiles and the same offline documents in Safari and Plume. Alternate browser order across five pairs. Start at comparable charge and temperature with identical brightness, refresh rate and networking. Repeat a ten-minute sequence six times per hour. Read for four minutes, scroll for two, switch among five pages for one and idle for three. Keep unrelated apps and extensions constant. Report interrupted trials separately. Never retire a protection to improve a result.

### Question surfaces

The shape uses one path and system glass, with no page snapshot, display link or repeating timer. The document keeps the resting rectangle for a 120 ms empty return during its existing 180 ms input shield. Profile this alongside the sidebar, shelf, genie and grid. Compare an immediate presentation with a long host, a busy backdrop and a stationary open card. Measure before drawing conclusions.

### Optional iCloud sync

Only enabled <doc:SyncFlow> schedules a comparison after changes or activation. Keep encoding, validation and reconciliation off the main actor. Measure merging 1,000 synthetic bookmarks separately from CloudKit latency.

### Release checks

A configured release checks on launch and activation at most once every six hours per process. Opening About or choosing Check for Updates can check sooner. They share one job. Progress crosses to the main actor only at whole percentages and keeps at most one pending value. No repeating timer or always-running helper is needed. Use the start fixture for baseline overhead and separately measure signed downloads and quit on a disposable installation. Hash files in 1 MiB blocks. Decline constrained or expensive networks.
