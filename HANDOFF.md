# Plume browser work in progress · 1 January 2027

**NOT FINISHED:** Keep this branch out of a release until the Mac window warnings, iPad keyboard failures, Duo Find failures and final verification below are resolved. The owner approved one WIP commit and push. There is no successful verification receipt for this snapshot.

## What this branch contains

The branch starts from local `develop` at `1c9e77a`, twelve commits beyond the remote `develop` at `8cf0274` when saved. Use `git log --oneline 8cf0274..1c9e77a` for the integrated work and `git diff 1c9e77a..HEAD` for the follow-up. Earlier work includes search history and suggestions, Mac search and pinned artwork, the Start Page clock and iPad sidebar (`7efd852`), interrupted site icons and theme color (`4da7740`), keeping Find open after a tap (`870b7aa`), and blocked device and HTTP notices (`3edfbfb`).

This checkpoint adds iPad sidebar fixes, a wait for the actual Manage Spaces button, a more precise sleep test, partial Mac test-window cleanup, a changelog entry and corrections to Testing, Touch Interface and Tabs in DocC. No experimental shortcut handler or Duo layout fix is in the app. The changelog's Find entry covers the earlier tap race. It does **not** establish that the first shortcut works or that the field fits on Duo.

## Mac verification blocker

The direct Mac test process crossed AppKit's 100-window threshold twice on each full run. These are runtime diagnostics. Xcode's successful test result on the retry did not satisfy `AgentTools/plume check`.

| Run | First warning | Second warning |
| --- | --- | --- |
| Merged source at `1c9e77a` | `NSWindow` at 101, created by `WebViewHarness` in `PrivateWebKitTests` during adaptive dark mode | `_NSAlertPanel` at 118 |
| Same source with only the two lines in `ChromiumCallTests.swift` staged | `NSWindow` at 101, created in `ProxyKillSwitchTests` during the unreachable required proxy case | `_NSAlertPanel` at 114 via SwiftUI's alert bridge |

Warning text with process-specific identifiers omitted:

~~~text
[Window] WARNING: NSWindow has detected an excessive live window count of 101.
[Window] WARNING: NSWindow has detected an excessive live window count of 118.
[Window] WARNING: NSWindow has detected an excessive live window count of 101.
[Window] WARNING: NSWindow has detected an excessive live window count of 114.
~~~

AppKit reports once per class. The allocation that crossed the threshold need not own any of the earlier windows. The fixture now sets `window.isReleasedWhenClosed = false`, closes the engine, detaches content and calls `window.close()`. The count still crossed 100.

- [ ] Measure live windows before and after suites in one process. Inspect retaining paths with Instruments or Memory Graph. Check teardown on failures and cancellations, delegates, handlers, pending tasks and retained views in Chromium tests, proxy fixtures, WebKit harnesses and alert presenters. Confirm deallocation after the run loop drains. Avoid attributing a leak to the last stack alone.
- [ ] Repeat the entire direct run below with the simulator shut down for diagnosis. Check the full log for both classes and verify that the counts return to baseline. Do not filter warnings, split the suite to hide accumulation or weaken assertions.
- [ ] Recheck `ChromiumCallTests.theCertificateListComesFirst()` (delivery was `.late` instead of `.confirmed`) and `ChromiumTests.addedExtensionWorks()` (badge never reached `"1"`). Both failed under heavy concurrent load, then passed in isolation and in the full retry. Heat was never established as the cause.

The retry passed 1,152 unit tests and five UI tests, zero skipped. Unit time was 639.744 seconds. The gate rejected the two warnings. `AgentTools/plume verify` reported `NOT FINISHED: Missing checks.json. See AgentTools/plume status.` There is no clean finish or after profile.

The following selections reproduce the direct part of the run. Warn anyone using the keyboard and pointer first. The tool operates on the staged change. With touch edits staged, supply the simulator options described below as well.

~~~sh
AgentTools/plume check --unit '*' --ui \
  'BrowserUITests/`Command-F right after a click in the page keeps Find open`()' \
  'BrowserUITests/`Find stays above the page and Escape clears the phrase`(appearance:)' \
  'BrowserUITests/`Find moves to the next match and back`()' \
  'SitePanelUITests/`A device that macOS blocks is explained above the page`(device:)' \
  'StartPageUITests/startTyping(appearance:)'
~~~

## iPad keyboard · SwiftUI only

**Confirmed on hardware.** On the offline page the physical keyboard failed to open Find even after repeated ⌘F. ⌘L opened the address field. The owner saw ⌘W close a tab on its first press in the installed app. Automated ⌘W failed on fresh launches and later results varied. Keep that distinction when reporting the bug.

- [ ] Add separate cold-launch cases in [TouchPageUITests](PlumeUITests/Touch/TouchPageUITests.swift). Use [startTouch](PlumeUITests/Touch/TouchSupport.swift) and the existing `Self.document` helper. For each of `touch` and `mac`, pass `["-uitest-layout", layout]`. Confirm the Tabs button or Hide sidebar button respectively. Use both appearances. Give every first key a new launch.
- [ ] Open `birds.example` with `<p style='margin:140px 60px'>Every feather has a shaft</p>`. Wait for the text, verify no search field, press ⌘F once as the first input. Require a hittable field within five seconds, enter `shaft` and verify its value and match. Repeat immediately after tapping the text. A new deliberate tap in Notes must dismiss Find and allow typing. The existing after-tap test sends ⌘1 first. It passes warmed up and misses the cold failure.
- [ ] Launch `birds.example` then `nests.example` in one window. Confirm the second is current and there are two tabs. Press ⌘W once. Within eight seconds only the first should remain. Check the tab count or sidebar rows `tab-1` and `tab-2`. Repeat manually on the same Debug fixture. In separate launches check ⌘2 and ⌘L as controls. Confirm shortcuts cannot act behind a private lock or an unanswered question.

Automated first ⌘F failed on simulator and physical iPad in both layouts, including immediately after a tap. First ⌘2 worked. Following it with ⌘F worked in the touch layout but failed at least once in the sidebar. Swapping bindings made ⌘2 open Find and accept input while ⌘F failed to switch tabs. Waiting five seconds did not fix ⌘W. More → Find worked on iPad.

A temporary probe showed a ready, attached page and zero button actions on first ⌘F. A second synthetic press reached the action. Check delivery of reserved shortcuts and scene focus before changing WebKit's later tap handling. Trials with visible or always-installed buttons, binding placement and localization, replaced commands, custom menus, default focus, focused key handlers and key-down/up phases did not resolve it. The probes were removed. Keep this SwiftUI-only. No UIKit keyboard bridge, global remaps or warm-up keystrokes as a fix.

## iPhone Duo · Find on both displays

Use the existing **Find in the More card opens the search after a tap on the page** test in `TouchPageUITests`. Tap the offline text, open More → Find, wait for the field to remain open for two seconds, type `shaft`, verify the match, then tap the page. Run light and dark. Unlock the device and confirm the active display with Device Hub, `xcrun devicectl device info displays --device <device>` and the XCUI window frame. An unfolded phone sometimes still used the outer display.

- [ ] **Closed, 466 × 678 points.** Find accepted text and highlighted the match. The final page tap failed `search.waitForNonExistence(timeout: 5)`. Confirm the new tap reaches the page, dismisses the field and restores page input.
- [ ] **Open landscape, 951 × 669 points.** The match was highlighted in both appearances, but the field was at approximately (203.16, 667), size 501.67 × 43. Only two points were inside the window. Require `app.windows.firstMatch.frame.contains(search.frame)` and `search.isHittable` with keyboard up and down. Check rotation, reopening, and switching displays with Find active.
- [ ] Trace [TouchDocument.find](Plume/Utilities/Engine/Touch/TouchDocument.swift), [LivePage](Plume/App/Touch/Pages/LivePage.swift), [PageHost](Plume/App/Touch/Pages/PageHost.swift), [WindowReader](Plume/App/Touch/WindowReader.swift) and Stage sizing. Compare the actual page bounds, keyboard and safe area during presentation. Preserve the three-second protection against delayed focus after a tap and the ability of a new touch to return focus. Highlighting alone is insufficient.

## Fixes that still need wider checks

| Change | Result on physical devices | Remaining check |
| --- | --- | --- |
| [MacAddress](Plume/App/Touch/Sidebar/MacAddress.swift) and [MacSidebar](Plume/App/Touch/Sidebar/MacSidebar.swift) | The original audit reported partially unsupported Dynamic Type for “Not secure” in three tests. Only the header stays capped. Above Large the warning gets its own line. Sidebar audits in light and dark and the pinned audit passed without exclusions. | Rerun `TouchScreensUITests` case “The Mac’s style needs a window with room for a sidebar”. Inspect the largest text, long Spanish strings, HTTP and secure addresses, narrow windows, both layouts and rotation. Landscape captures cropped the trailing area. |
| [TabsView](Plume/Tabs/Views/TabsView.swift) and [TouchSidebarUITests](PlumeUITests/Touch/TouchSidebarUITests.swift) | Manage Spaces began at x = −91.5 points. Waiting alone failed. Letting SwiftUI choose the iPad popover edge and waiting for a hittable button passed the sideways space-switch test. Mac retains the trailing edge. | Repeat the whole sidebar suite including keyboard, hover, drag, pins, scrolling, private spaces and both Mac schemes. |
| [PageSleepTests](PlumeTests/Utilities/PageSleepTests.swift) | The built-in page restored y = 0 instead of 540 on iPhone Air, including a low-load repeat. Duo saved zero on iteration three. The test now sets a unit-scale viewport, waits for layout on iOS, checks both saved and restored y = 540 and yields between polls. No runtime sleep change. Duo passed 20/20 after the change, ten each for built-in and simulated website. iPad passed 5/5. | Repeat the original iPhone Air failure and both Mac schemes. Keep the exact assertions. Investigate production restoration if a correctly laid-out page still fails. |

## Coverage and final checks

The broad runs below used **merged source before these follow-up edits**. They cannot certify this branch tip.

| Destination | Evidence |
| --- | --- |
| Direct Mac Debug | 1,150/1,152 units initially. See warnings and staged retry above. |
| Mac App Store Debug | 790 unit and five selected UI tests passed, no skips. |
| Generic unsigned Release | Direct Mac, Store Mac and Store iOS built with no compiler warnings. Both unsigned Store inspections passed. |
| iPhone Air simulator | 697/698 units, 47 UI passed and seven iPad-only skips. Coverage included address and bar, downloads, notices, large type and More → Find. |
| iPad Air 13-inch (M4) simulator | 698/698 units. Separate first-key probes failed. |
| Physical iPad Air 13-inch (M4) | Initial 14/18 selected tests. Both download layouts and warmed Find passed. The three Dynamic Type failures and space menu hit failure prompted the changes above. |
| Physical Duo | Separate focused runs on each display passed six cases and failed one Find case. See the specific failures above. |

**Environment.** Xcode 27.3 (27C47), macOS 27.3.1, simulator OS 27.3 and devices 27.3.1. The fanless MacBook Air saw high load with simultaneous Mac and simulator work. Isolated runs were nominal or fair without a thermal warning. Prefer physical devices, three build jobs and a single test runner. Avoid concurrent builds. Simulators were stopped at the owner's request.

**Other warning.** The initial iPad hardware invocation reported `xcodebuild: WARNING: Using the first of multiple matching destinations:` for arm64e and arm64 on the same device. Later runs selected the architecture explicitly. Use `xcrun devicectl list devices` and the current destination. Use existing local signing, an unlocked device and the separate Debug app. Example for a focused rerun after setting `DEVICE_ID` locally:

~~~sh
xcodebuild test -project Plume.xcodeproj -scheme 'Plume App Store' \
  -configuration Debug -destination "platform=iOS,arch=arm64e,id=$DEVICE_ID" \
  -jobs 3 -parallel-testing-enabled NO PLUME_BUNDLE_SUFFIX=.debug \
  -only-testing:PlumeTests/PageSleepTests
~~~

- [ ] Read [AGENTS.md](AGENTS.md), [the workflow](AgentTools/README.md) and linked flow docs. Check `AgentTools/plume status`, both Git diffs and the current SDK. Reopen the project through Xcode MCP before DocumentationSearch. Check Apple Markdown and installed Xcode skills for SwiftUI, Swift Testing, device interaction and Instruments before editing. Start a fresh task for new work at this HEAD.
- [ ] Preserve a comparison with `1c9e77a` for the pending changes. One earlier `AgentTools/plume profile before --fixture article --seconds 10` trace recorded 10.896 s, 577 samples, 440 ms main-thread weight and 37,560,928 executable bytes. No matching after trace exists. Measure before and after on the same Mac, SDK, workload and template. Review main-thread stalls above 33 ms, memory, wakeups, frames and binary size. Do not reuse an old receipt for a new HEAD.
- [ ] Rerun Start Page search, opening a pin, Back, history, settings and clock in Mac and touch layouts. Repeat offline interrupted navigation and Stop/Back icon and theme tests in `PageEngineTests` (previously passed). Check cancellation before and after commit, stale and cross-origin responses, malformed input and isolation across spaces.
- [ ] Exercise `TouchNoticeUITests`, blocked camera, microphone and location fixtures, HTTP exceptions, denial and dismissal. Preserve ten seconds for blocked devices, four for HTTP and persistent notices with VoiceOver or Switch Control on touch. Check light/dark, contrast, Reduce Motion, Reduce Transparency, keyboard, VoiceOver, Switch Control and offline/error states. Manual assistive technology coverage is incomplete.
- [ ] Keep automated runs offline. Live NASA Stop/Back, real site permission prompts, real sign-in and the owner's browsing profile were outside the checks. Do not use personal data, change permissions or sign in for a test. Manual Start Page checks on Mac and phone remain incomplete.
- [ ] Run full Debug and unsigned Release checks on the exact reviewed source, both Mac schemes separately, iPhone, Duo closed/open and iPad in both styles. Repeat Store inspections and DocC. The current `plume check` uses the staged diff and requires a simulator for touch UI. Arrange simulator use with the owner first. Add e.g. `--device 'iPad Air 13-inch (M4)' --store-unit '*' --store-ui TouchSidebarUITests TouchPageUITests TouchScreensUITests TouchNoticeUITests TouchDownloadUITests` to the direct command. Investigate failures and skips. Physical runs supplement those checks.
- [ ] Review the complete branch diff as well as each new staged change. A clean check on a later, smaller diff alone does not cover this WIP. Record actual evidence, exclusions and blockers in the private review, run `AgentTools/plume finish` and `AgentTools/plume verify`, and resolve all warnings before merging. Remove this temporary handoff once the remaining work is tracked and verified.

On the original Mac only, private evidence is under `.git/plume-maintenance/merged-browser-checks/`. See `NOTES.md`, `review.json`, `direct.log` lines 20212 and 23100, `checks-n7zakbkl/test.log` lines 20877 and 23047, `ipad-hardware`, `pad-large-warning`, `pad-sidebar-geometry`, `duo-first` and `duo-inner`. Experimental test copies include `TouchPageUITests-hardware.swift`, `DuoFind.swift` and `DuoSleep.swift`. Keep logs, traces, screenshots, signing files and device identifiers private. Retain the original worktrees until verification is complete.
