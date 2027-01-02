# Testing

How to verify Plume with isolated profiles and offline fixtures.

## Overview

### Platform coverage

Check every change against the table before choosing tests. Follow the behavior from its owning flow to each interface. Check <doc:AppStore> for intentional differences and <doc:TouchInterface> for the layouts. A shared tab change, for example, can affect every row even if no view file changed.

| Destination | Scheme | What to exercise when affected |
|---|---|---|
| Direct Mac, macOS 26+ | `Plume` | Mac windows, keyboard and pointer. For browser changes cover WebKit and Chromium where supported. |
| Mac App Store, macOS 26+ | `Plume App Store` | Repeat the Mac workflow with WebKit. Check that excluded features leave no controls or code behind. |
| iPhone, iOS 27+ | `Plume App Store` | Try the compact layout with touch and the software keyboard. Check rotation and safe areas. |
| iPhone Duo | `Plume App Store` | Check closed and open (iOS 27.1+). Change posture during the action and verify selection and focus survive. Check the fold gap for split pages. |
| iPad, iPadOS 27+ | `Plume App Store` | Try both bar and sidebar styles. Resize from narrow to wide and check touch, pointer and hardware keyboard. |

For shared logic, run the same offline regression on each affected destination. For interface changes, exercise the relevant interactions in the table and compare captures on each affected layout. For a direct-only feature such as Chromium, test its behavior in the direct app and verify its exclusion from the store builds. For changes to saved or synced records, check that another supported build can read the same offline fixture without losing fields it doesn't use.

`AgentTools/plume check` runs selected tests with the direct Mac scheme. Its unsigned Release checks inspect one macOS and one iOS App Store product. They cannot exercise a device layout. In Xcode select `Plume App Store`, choose each affected destination and run the relevant cases from `PlumeStoreTests` and `PlumeStoreUITests` in the Test navigator. These targets share test files with the direct app. Check `PlumeStoreTests.xcconfig` and confirm the intended cases actually ran.

Record the scheme, OS, device or simulator, layout, cases and outcome for each applicable row. Give a concrete reason for each exclusion. Keep blocked checks separate from exclusions and report them with `NOT FINISHED:`. For example, a simulator run cannot establish real-device call or passkey behavior.

### Engine changes

For engine changes, switch the space default while the selected page is loading. Check that it stays in place until Reload and then switches once in the same tab. Repeat in both directions with a site rule, a changed selection and a device grant to verify they block replacement. Run the Browser UI tests for the current tab and the Chromium fixture. Measure the rendered border after Command-plus, equals, minus and reset. Check an off-center target after repeated pinch gestures and scroll in both engines. Verify a new gesture on a magnified document keeps its own starting point. At normal size, pinch inward in each engine. Keep moving after the grid covers the page and lift past halfway. All Tabs should stay open. Repeat with a reversal or a window switch and check that the grid closes without zooming the page. Run the Chromium shutdown case without another app or test host using the same service. The quit case asks the engine to save and exit through the same call the app makes when quitting. It must disconnect on its own before the wait ends, and the next page must start a fresh engine. To check a real quit, open the offline Chromium fixture, quit Plume and read launchd’s log for the engine service. The engine must exit before the host, never during teardown of process-scoped services. For site rules, run EngineRulesTests, ChromiumTests and the SitePanelUITests engine rule case in both appearances. Cover a parent domain with a more specific subdomain rule, a port, an IP address, malformed and credential-bearing input, the 256-rule limit, a record moved to another space and an earlier digest rule that lists itself once its site opens.

For a proxy restart, run ProxyKillSwitchTests, TabsTests and the SitePanelUITests proxy cases. The start-page test blocks real WebKit and Chromium preflights using a simulated endpoint and uses local content after manual or automatic retry. For a separate transport check, route a reserved test host through a loopback HTTP CONNECT fixture. Stop the listener, verify the local block, then restart it. Check both a site rule and All Traffic in two fresh views sharing a nonpersistent store. Require a tunnel at the fixture for each load, with failover disabled.

For a change of proxy rules, run ProxyRouteTests, ProxyRuleTests, ProxyChangeTests and ProxyKillSwitchTests. They compare the rule engine with WebKit’s settings, its content rules and Chromium’s script, and check older or deleted rules, waiting changes and path rules in the real engine. Run suites that open Chromium one after another, because they share one engine. The test app can’t accept connections. To see which server macOS picks, or whether a WebSocket survives a change, use a small program outside the sandbox with a proxy on 127.0.0.1 and a reserved host.

### Test suites

A feature is finished when its tests would notice it breaking. Plume has two kinds, both written with **Swift Testing**:

| | Unit tests | UI tests |
|---|---|---|
| Folder | `PlumeTests/<Flow>/` | `PlumeUITests/<Flow>UITests.swift` on Mac, `PlumeUITests/Touch/` on iPhone and iPad |
| Test | Models, data, services, rules, and WebKit behavior | What a person does: click, type, use the keyboard, see the result |
| Uses | `@testable import Plume`, the flow's fakes | `XCUIAutomation`, the running app |
| Direct Mac command | `AgentTools/plume check --unit SuiteName` | Add `--ui SuiteName` to the same command |

Apple now supports UI tests in Swift Testing: `@MainActor` suites with `@Test`, `#expect` and `XCUIApplication`. Don't write new `XCTestCase`
classes. The one exception is performance tests that need `measure`, such as `XCTApplicationLaunchMetric`: those stay in XCTest.
Read Apple's `modernize-tests` skill before writing the first test of a session.

### Offline design previews

When a fix or feature changes shelf interaction, window materials or their accessibility behavior, update the corresponding Lab preview and its checks in the same pull request. Compare it with the running browser. Explain intentional differences, such as adjustable timings or a synthetic wallpaper. Keep unrelated features in their owning flow. Browser tests remain the source of truth for shipped behavior.

Run the `Lab` scheme on My Mac. Choose a preview or add launch arguments in a local, unshared scheme. Use **All Previews** or press Escape to return to the picker.

- `-lab-experiment shelf -lab-focus 2` previews keyboard focus. Check Tab, the arrow keys, Space, pointer motion, Reset to Defaults and Reduce Motion. Hover the first and last icons and verify that each name stays centered and inside the row throughout magnification. For a bounded Instruments run, use `-lab-experiment shelf -lab-sweep 3`.
- `-lab-experiment surfaces -lab-backdrop busy` shows window materials over a synthetic wallpaper. Check the sidebar and start page in both appearances, then enable Reduce Transparency.
- Use `-lab-look light` or `-lab-look dark` for repeatable comparisons. Record local measurements and captures privately. Build Lab in Debug and Release and verify the signed entitlements. Run the maintenance tests for layout and network restrictions.

### Assistant consent

Run `SettingsTests` and `SettingsUITests/assistantSettings(appearance:)` for setup, quoting, client display, missing or malformed opt-in and keyboard dismissal. Verify disabled launch and revocation during an open request. Use isolated client settings and leave the system clipboard untouched. Run `BrowserAssistantTests`, `ProtectionTests`, browser, navigation and proxy coverage, and `BrowserUITests/assistantConsent(appearance:)`. Run `AssistantProposalTests` and `BrowserUITests/automaticBrowsing(appearance:)`. Use local wire fixtures for both protocol eras, cancellation, invalid input, oversized frames, stale decisions, expiry, hidden documents and denied navigation. In a disposable Debug launch check the real pipe, EOF and revocation. Check WebKit-only guidance in discovery and tool descriptions. Verify separate automatic and JavaScript choices, site and session grants, stale requests, cancellation, session teardown and blocked destinations. Exercise the bounded document commands on nonpersistent offline HTML. A simulated page has no server trust. Keep production trust checks in place. Verify encrypted request tampering, cross-space bookmarks, duplicate routes and the separate ordinary-window confirmation. Check both appearances, narrow Spanish, keyboard refusal and accessibility.

### Building MCP in Xcode

Build the Plume scheme for **My Mac** in Debug and Release with no package configuration or architecture override. The build should resolve no packages. Debug uses the active Mac variant. Check both Release slices with `lipo -archs`, verify signatures and run `ProtectionTests` in Debug. See <doc:xcode-security-settings>.

### Chromium releases

Test the Plume scheme with an empty runtime directory in an isolated account. Verify that Run installs the checkout’s pinned version, a second build works offline and modified resources stop the build. Run `AgentTools/browser-check` for the same browser assertions used before publication. The tests require a signed Debug host and offline pages. A new engine passes only if a cookie survives an engine restart in one space without reaching another, a site keeps its own subdomains’ cookies, quitting waits for the engine to exit, a plain HTTP page runs no scripts and an added extension works. For that, a tiny extension written by the test blocks a request that the same page makes without it, finds its tab, sets its button, answers a click with a script in the page and opens a popup of the right size. It never ships with Plume and is removed afterwards. Each of these must report a pass by name. The disposable profiles are erased afterwards. Each `PLUME_BUNDLE_SUFFIX` keeps its own Chromium profiles and key, so one copy never waits for a password to open another’s. Use a suffix that ends in `.debug`, and one run at a time for each suffix. Check the automated version and engine fixtures with `python3 -IB AgentTools/test_release_version.py`, `python3 -IB AgentTools/test_chromium.py` and `python3 -IB AgentTools/test_automatic_cef.py`. The selector cases shuffle the index, list other branches first, mix archive formats and conflicting records and attempt rollbacks. The freshness cases cover lag, a due migration, an ended branch and malformed replies, all offline.

### Minimum coverage

- A flow with code in `Models` has tests in `PlumeTests/<Flow>/`. Code in `Utilities` has tests in `PlumeTests/Utilities/`.
- A flow with a main view has `PlumeUITests/<Flow>UITests.swift`, and that file runs `performAccessibilityAudit`.
- Verify every result against the staged source tree, current toolchain and selected suites. An empty run or a missing selected UI suite fails.

### Select by risk

Follow <doc:Maintenance> for new work. Reproduce the failure and choose the smallest offline test that would catch it. Run the owning suites, including affected security cases. For visible behavior include keyboard operation, both appearances and an accessibility audit. Warn the user before UI automation takes the pointer and keyboard.

Expand to callers, other spaces, negative cases and regression tests when touching shared code, build settings, storage, permissions or navigation. Shared and sensitive paths require at least two relevant unit suites and include `ProtectionTests`. Use complete targets for broad impact when needed. Never omit a failing test on a retry. Explain the selected scope, any unavailable automation and any unresolved failure.

`AgentTools/plume check` uses a fresh copy of staged files and an isolated Debug bundle. Test arguments accept suites or exact method identifiers. A quoted asterisk selects a target. Empty, failed, skipped and unmatched selections fail. The same command runs privacy and layout checks, lints staged Swift files and builds strict DocC for catalog or runtime changes. Tool changes run the offline Python checks. See `AgentTools/README.md` for examples.

Review actual signed entitlements whenever signing, build or security boundaries change. Debug evidence does not establish Release behavior. Arrange separate authorized checks for Release-only changes. Never archive or export as a side effect of testing.

### Unit tests

- Cover what can go wrong, not only the happy path: empty, very long, cancelled, failed, twice in a row.
- Use `@Test(arguments:)` for the same check over many inputs, such as hostile addresses and file names.
- Add regression coverage for each threat identified in the change.
- When fixing a bug, write the test first and watch it fail.
- Tests generally run concurrently. Keep state independent and avoid fixed waits. The website message, script policy, navigation, sleep and page engine suites each stagger their own WebKit launches to reduce contention under the sanitizers. The download suite does the same for quarantine and file checks. Other suites still run concurrently. Wait for the event. Give each independent action its own deadline so earlier actions cannot consume its time under a sanitizer.
- The copy Xcode runs unit tests in has two extra sandbox exceptions that Xcode adds itself: it can read the whole disk and talk to the test system.
  So a unit test can prove that Plume can't *write* outside its container, not that it can't *read* there. A normal build has neither exception.

For ordinary navigation and Instant Back, load offline pages with open and closed shadow roots, a page above the element limit and a simple control page. Include an embedded editor. Check card capture separately with a plain article, a password field under a closed shadow root, a closed component without controls, and a detached observer. Only the plain article in this set may supply a sleep picture on macOS 27 or later. Temporary cards may also show the component without controls. Untouched pages should proceed even after synthetic input. Repeat in a sign-in session where only the simple control may proceed in a detached view. A missing observer must never certify that the page is clean. Cancel the simulated request after inspecting the decision.

### Start page checks

Launch Debug with `-uitest-start` for offline pins. Add `-uitest-more-pins` for three groups at a typical window size. The automatic tests also use `-uitest-native` for an opaque synthetic backdrop and local page responses even with no pins. Document fixtures use `-uitest-article`. Check the exact field value before Return when testing punctuation. Keyboard layouts can change the characters typed by automation.

Check the dot and spoken state of a sleeping pin, open a closed one, and return with Command-T followed by Return. Hide the sidebar and use Command-L, Down, Right and Return. For a visual review use only `-uitest-start` and put a separate test window underneath. Compare both appearances over a pattern and over solid white and black. Keep private content out of the frame. The automated backdrop hides changes behind the window. The launch test uses XCTest for the launch metric only. Use App Launch on a separately identified Release build for the warm target.

With `-uitest-native YES -preview-command-library YES`, click the Start Page field and type “example”. Check the chart bookmark and cove visit, then press Escape and confirm that clicking again carries over a local draft.

In Debug, combine `-preview-command-library` with `-uitest-sidebar` and enter “example” in Command-T. Check two open tabs, the chart bookmark and the cove visit. Move the selection by keyboard without altering the field. Private windows must omit both library rows.

Use `-uitest-sidebar` with `-uitest-tab-picture` to render two offline WebKit pages with different headers, search fields, menu and volume controls and hidden frames. Verify the background page on hover, each page separately in All Tabs and dismissal in both appearances. WebsiteMessageTests checks pixels before and after detaching the view, sensitive search hints, visible sandboxed frames and the stricter sleep rules. The tab menu and overview use titles and omit dormant pins.

Drag an offline pin along the shelf and check that the sidebar follows. Drag another just off the glass and back, then well away and let go. Compare the cloud with the Dock’s in both appearances. Turn on Reduce Motion in System Settings and repeat, because `-uitest-still` doesn’t reach the shelf. Remove the last pin too, because the cloud must finish over the empty shelf. In a private window the menu must not offer Edit Pin. ShelfLiftTests covers the distances and the cloud’s pieces. PinEditingTests covers refused addresses, open pages and an address changed on another Mac. The Lab shelf previews size and magnification only, so check dragging and removal in the browser.

Use the offline pins to open Maps and choose Back. Combine `-uitest-start` and `-uitest-closed-pins` to repeat with only closed pins and no selected tab. Check for motion and a working Back button. Repeat with `-uitest-still` to exercise instant transitions in Debug. Also reverse midflight with Escape and a click. Try a narrow shelf, switch windows during capture, and confirm that a permission request takes priority. Measure page readiness with and without motion using the same offline response.

Run Debug with `-uitest-native YES -uitest-start YES -uitest-heavy-pin YES`. The fourth pin, Maps, opens an offline WebKit article with 8,000 decorative tiles. Each trial starts with that pin closed. Use Animation Hitches and Points of Interest to compare the same launch with `-uitest-still YES`. Time from “Offline pin selected” to “Offline pin loaded” measures the selection through WebKit’s completion callback. Measure visible frames separately. Neither event carries page details or runs in Release.

### Command bar checks

Use `-uitest-native YES -uitest-sidebar YES -uitest-command YES` in Debug for a local article with an offline suggestion provider. Type “sea star” and move down to the open tab. In the App Store version, answer the first-use question. Confirm the offline suggestion appears without a settings switch and the draft remains unchanged. Check cancellation, rejection of address-like edits and the exact outgoing request with an offline fake.

### Permission accessibility

Verify long site names against the complete accessible label or value. Long identifiers can abort the test runner during predicate construction. Check that Reload works with site settings open and remains unavailable during a blocking decision.

Use `-uitest-article YES -uitest-permission YES -uitest-long-requester YES -uitest-narrow YES` for an embedded camera and microphone question in a narrow Debug window. Check the full caller and parent domain with VoiceOver. Repeat in Spanish. Use Escape, verify the saved denial is absent from the page, then open Site permissions to check and reset it. Verify outside dismissal and repeat with the sidebar hidden. Repeat with `-uitest-location YES` and with the simulated active camera. A competing leave warning should offer Stay without granting access.

The automated narrow-window case drags the actual window to its minimum, verifies another drag cannot shrink the window further and checks that the safe action remains clickable. The split, floating sidebar and site popover audits use the 1320 × 816 design window so the system can sample the article outside the overlay. Restore the previous size after each case. Keep the full audit running even when a smaller display limits the drag.

### Sidebar checks

Run `TabsUITests/hoverExit(appearance:)` with both Mac schemes. Reveal the hidden sidebar, click below the last tab and move onto the page. Repeat with a tab and the address. The panel must close each time. Move onto the page with Spaces, Downloads or site information open. The panel must stay until the popover closes, then leave without another click.

Offline launches start with the standard sidebar. Add `-uitest-remember YES` to `-uitest-sidebar YES` to keep the size between launches. To judge the sidebar by eye, also add `-uitest-showcase YES`, which gives all eleven sample tabs an icon and an offline page. Drag the edge through all three sizes in both directions, double-click it and use the arrows. Rest the pointer on a pin in the first and last column and on an icon. Close each with its badge, then with the button in its card, moving there slowly and across other pins. Repeat with the sidebar floating over the page. Repeat at the minimum window size, with 300 tabs through `-uitest-many-tabs YES`, with Reduce Motion and with VoiceOver under the pointer. Hide the icons, pause at the edge and choose Show Sidebar in the panel. The icons must return. Run SidebarSizeTests, SidebarPresentationTests and the `sidebarRail(appearance:)`, `sidebarEdge()` and `rememberedSidebar()` window tests.

Use `-uitest-opening-address YES` for a page that never finishes opening. Click its address, press Command-L and open it from the icon. The whole address must be selected each time, without a lock or site information.

Change Show or hide sidebar in Settings → Shortcuts, try Control-Command-S with focus on a page, then restore defaults. Check that Shift-Command-S still opens the PDF panel in an eligible window. Use Command-S on the offline sidebar fixture and move to the left edge. Compare the vertical centers of the three standard window buttons with the sidebar toggle on launch, during hover and after the shortcut restores the column. Open a second window and close it. Check all three original controls for alignment, separation and hit testing. Click the expected close position. A separate test reattaches the header and verifies the original buttons survive. Check that hover preserves the page frame. The hosted layout test follows a real offline document through seven widths in both directions, with the ordinary script policy and with scripts off. Verify the viewport edges and center, draft, location, hit testing and absence of a picture. A separate test checks rapid reversals. Check the rendered article title and illustration as well as the frame. Use a page with a field created by a script and measure its CSS viewport at seven widths. Confirm that it stays awake. Measure movement in the running app, including the last visible frame after fitting the column. A standalone view can have different script settings. The offscreen layout test also checks that a question preserves the entire document frame, excludes the page from accessible navigation and intercepts clicks in the middle and at all four corners. Restore the fixed column and check the original width. Click Hide Sidebar and move directly to the edge without crossing the page first. The panel must open after the same pause. Check both presentations with the accessibility audit and click the floating close button in the test window. Try Command-L with `-uitest-navigation` to change authority without contacting a server. Check that the hidden sidebar leaves the page clear and that reopening it shows the new host. Hover over an open row to close it. Close the final page with Command-W and repeat on Start to close the window. Use `-uitest-hidden` with `-uitest-permission` for a pending request. Its decision buttons must remain still when a pointer approaches the edge. Add `-uitest-question` to `-uitest-sidebar` to see a simulated leave warning over the illustrated document.


Use the window attachment for layout and the display check in <doc:Look> for glass. Never attach a desktop capture.

Launch Plume Debug with `-uitest-sidebar` for an offline space containing closed and sleeping pins and related pages. The simulated article has no server trust, so its address shows the warning. Add `-uitest-many-tabs` for 300 destinations including an oversized title. An offline WebKit test supplies a title with a direction override and an inline PNG. Check that the title is clean and the image bounded. Check exact-origin requests and cache hits with an offline fetch substitute. Verify expiry, eviction, malformed icon containers, unpinning, encrypted pin restoration and export omission. The mouse test reorders a child, crosses the pin boundary and closes a new tab without losing the original article. The keyboard test selects the next row and scrolls to the sixtieth tab. The performance attachment includes automation time. Pinning and unpinning the offscreen selection must reveal the same page in the pinned group and then at the end of the list. The quit warning must hide the tabs and Downloads from accessibility until cancellation. A separate Downloads test opens the empty list in both appearances, checks accessibility and dismisses it with Escape.

Choose a long page by click, Command-number and the sidebar’s arrow keys. Press Space each time without clicking the page and confirm that it scrolls. Repeat after closing the command bar, the address field and Find. Typing in any of these fields must never reach the page. A click on a row must not draw a focus ring around the list. The ring stays for keyboard use. Run `TabsUITests` and `BrowserUITests/chromiumKeyboard()` for both engines.

### Window checks

An offscreen browser window test resizes a simulated document 60 times, verifies the original page stays mounted and checks that a question intercepts hits until dismissal completes. It records the time spent in native layout.

Open Plume Debug with `-uitest-resize` to load a simulated article with 8,000 decorative tiles. Drag the lower-right corner. The visible scroll area should follow the top, trailing and bottom edges. The web document itself extends below the window. Enter and exit full screen and check that the smaller size returns. The attachment includes the gesture and automation overhead. For Spanish, launch Debug with `-AppleLanguages (es) -AppleLocale es_MX -uitest-permission`. Escape must deny the simulated request. The fake page holds its label in a document view so a disabled field style never compounds the browser’s dimming. After a location reset, retry opens a new document and must ask again. Deny that new request before checking the page content.

For pins in several windows run SharedPinsTests, TabsTests, SyncTests and the `TabsUITests` case with two windows, and TouchBrowserTests on iPad. SharedPinsTests opens windows through ``WindowSessions/restore(_:as:fresh:resting:)`` like the app. It covers changes from any window, a full window, a crash, a window that closes too early, lists from older versions and failed reads. By hand, open three windows, change the order of the pins in one, close them in any order and start again.

### UI tests

- Cover essential browser actions. For example, open a site, switch tabs, close a tab, use Command-T, go back.
- Find controls by their accessibility name or identifier, never by position.
- Check what the action changed, not that something is there. An element exists while it is far outside the window, a match stays found after a step that did nothing, and a button that is missing before a warning proves nothing about the warning. Set up the opposite first, then check the exact result.
- A test that would replace what was copied, or that looks at the Home Screen, is only compiled for a simulator. Never let one run on a person’s own device.
- Start the simulator a minute before a test that types, hovers or drags. On an iPad simulator that had just started, the first letters, pointer moves and drags were lost, and the same tests passed on it once it had settled. Start it before `AgentTools/plume check` as well, which otherwise starts it for the tests.
- Include the keyboard path, and run the accessibility audit on each screen in light and dark. Ignore an audit finding only with a written reason.
  Put auxiliary windows beside the article for contrast checks. The audit can include labels from both windows while sampling only the frontmost pixels. Capture the site popover directly because it can extend outside the main window.
  One is always ignored, through `isSystemContainer(_:)`: the nameless group that SwiftUI itself puts around a window's content.
  Use `performAccessibilityAuditAtAnyScale(for:excusing:)` for every audit. The system judges contrast from a few points. On a display without high DPI they often miss the thin letters, so readable text is reported. The helper measures all pixels of the reported element again, and text below 4.5:1 still fails. Every other finding counts as reported. No text is excused for its color. On iPhone and iPad the system doesn’t name the same texts on every run, so the test of every screen also measures all the text in sight. `ReadableColorTests` checks the color of every space on every surface.
- Type words with `enter(_:)`. Some keyboard layouts drop spaces and colons from `typeText(_:)`.
- The iPhone and iPad interface has its own tests in `PlumeUITests/Touch/`. `touchPlume(_:page:options:)` opens offline sites, and `page` replaces their content through `-uitest-page`. Give every suite the `.endsPlume` trait. If the next test ends the old copy instead, the runner loses the new one after about twenty seconds.
- Attach a screenshot when it helps. A picture still needs a person: UI tests don't prove that something looks right.
- With Plume's protections on, UI tests load only when the app and the tests are signed by the same team. If the test bundle "couldn't be loaded",
  fix the signing. Never weaken the app for a test.
- Xcode records the whole screen during UI tests unless told not to. The shared scheme turns that off, because other windows are private. A test
  attaches only Plume's own window. Create the app with `freshPlume(in:)`, which also works around what breaks without the recording.
- For light and dark, `freshPlume(in:)` passes `-uitest-appearance`, and Plume Debug changes only its own windows. The app it returns checks its first window after every launch, so a test for dark never passes on a light one. On iPhone and iPad, `touchPlume` and `startTouch` take the same `appearance`. Avoid `XCUIDevice.shared.appearance` because it changes the appearance system-wide. Check the picture with `matches(_:sampleLeadingPadding:)`, so a dark test can't look at a light window.
  The notebook status can cross the middle of the window. Sample the sidebar and page backgrounds in their leading margins before and after blocking JavaScript.
- When a touch audit flags a clipped label, inspect its screenshot at the largest text size. The growth check uses Vision’s `RecognizeTextRequest` to compare the actual words in order. Check punctuation-heavy labels such as the search shortcuts in both orientations. A taller frame alone can still hide the last line.
- Add `-uitest-layout mac` for the Mac’s sidebar and start page on a wide iPad. `TouchSidebarUITests` types, moves the pointer, scrolls and carries a tab there. In both layouts, launch separately for Command-F and Command-W. Press each as the first key after launch. Check that Find accepts a phrase and that Close removes only the current tab. Repeat Command-F immediately after tapping the page. Use both appearances and start a fresh window for Command-L and Command-2 as controls. Confirm a pending site question or the private lock prevents a shortcut from reaching the page.
- Use a connected hardware keyboard for each cold launch. In Simulator, check I/O → Keyboard → Connect Hardware Keyboard. XCTest can detach the simulated keyboard after typing, even while the menu stays checked. Reconnect it between launches if needed. Sending a key to prepare the app would miss the first-press failure.
- In More, choose Find on an offline article. Check the match count, the field’s full frame and whether it accepts input. Tap plain text to close it, then type in a page field. On iPhone Duo, compare the actual window and the active display in Device Hub. The inner display is landscape when the closed phone is upright. Check rotation and folding with Find open.
- Use `-uitest-blocked` followed by `microphone`, `camera` or `location` to simulate a system refusal without touching a device or its permission. `-uitest-notice-stays YES` keeps a notice until the test closes it. An open connection needs no option. `TouchNoticeUITests` types a private address and adds the exception in Plume’s own question.
- Warn before running UI tests because they control the pointer and keyboard. macOS may request permission on the first run.

### Checking saved tabs and web content

Use the offline router fixture to review a failed private HTTPS root in both appearances. Confirm that Escape returns to the error. With a saved exception for that exact host and port, the real tab must open the visit without the warning. Another port, another space or a private window must still ask. Verify that a simulated HTTP dashboard runs JavaScript only with an allowed script policy. Check same-origin navigation, alternate ports, credentials, proxy blocking, revocation and space isolation. Compare the in-memory WebKit stores before and after confirming a second service. Reject cross-device links and requests carrying credentials. The second view must install its own origin filter. In `LinkPrivacyTests`, require a live, matching space and reject stale replacement callbacks. Verify the exact HTTP and WebSocket filters for default and custom ports. The release job requires these offline checks before publication. Public certificate errors must have no HTTP action.

Seed an old profile with a cleartext exception. Reopen twice and require rejection on both attempts. An HTTP visit must lose its address on save. Test a harmless primary cause alongside a nested certificate failure on a second branch. Check that only the harmless case qualifies, and that more than eight errors rule out a visit even on loopback. Separately inject an HTTP address into a saved record and require rejection. For typed IPv6 loopback, compare encoded hosts on both sides so brackets remain consistent. Verify the original custom port and reject certificate errors.

For ordinary pages, verify the single isolated edit observer runs from document start. A website must see neither its edit flag nor its click function. Sign-in windows must have no observer. Use a square PNG inside an ICO for the successful decode and reject incorrect frame counts. Give both test extensions a valid description so an unrelated manifest error cannot hide an options failure.

### Settings

Open Settings with Command-comma. Verify that the six toolbar choices share a window, the last pane returns and the Window and Library commands select the intended pane. Check the space label after changing ordinary profiles. Confirm that private pages never supply an extension host. Review the active keyboard selection, reduced transparency, high contrast, long names and Spanish labels.

For the links to the privacy policy and support, run SettingsTests and the SettingsUITests case that opens them, and StageTests and TouchScreensUITests on iPhone and iPad. They check both languages, a full space and a missing window, and answer every address with the offline article. Open the real pages by hand before a release.

### Deep checks

For memory safety and concurrency changes, run the affected offline suites separately with `-enableAddressSanitizer YES` and `-enableThreadSanitizer YES` as appropriate. Inspect failures and leaks. Record results alongside the regular tests.

### Keep real browsing out of tests

- The Debug article and native UI fixtures supply a local response for restored and typed web addresses. Explicit simulated HTML takes precedence over the built-in article. The navigation regression checks the second address and the saved title after WebKit finishes loading. Keep fixtures self-contained. Simulating the main request alone cannot prevent a resource within the HTML from contacting a server.

- Check all architectures in the app executable and verify the running process uses signed pointers. For Release, run `lipo -archs` on the executable in `Contents/MacOS` and expect only `arm64 arm64e`.
- The **Debug** build is a separate app, "Plume Debug", with its own bundle identifier, so it has its own sandbox, cookies and history. Debug browsing uses memory. Profile tests use fresh random identifiers and synthetic cookies in this sandbox. They remove only their own stores.
  Run tests only in that isolated build. Keep Release browsing data separate.
- Use a temporary extension with a local options page to check context ownership, exact page matching, bounded fragment requests, foreign addresses, private refusals, switching, removal on unload and exclusion from saved and recently closed tabs. The Debug browser offers no live provider settings. Check each real dashboard manually in an isolated ordinary Release space.
- Browser model tests and previews use a fake page. The keyboard navigation test selects a Debug-only fake with `-uitest-navigation` and checks the displayed site and reload count. The failure test uses `-uitest-page-failure` to fail once, verify that progress disappears and require a successful retry of the article in the same window. Add `-uitest-offline`, `-uitest-unreachable`, `-uitest-certificate` or `-uitest-terminated` for a specific recovery screen. Use `-uitest-webkit-update` to display the relaunch notice. The recovery test checks its presence and audits contrast in light and dark appearances. The video test passes a silent, generated three-second clip from the UI bundle to a Debug simulated response. It starts playback, checks the window expands and exits by click and Escape. The article test uses WebKit itself. It loads the built-in offline article in a fresh in-memory store with no extensions, account access or restored windows. Debug windows use an in-memory tab store unless the relaunch test supplies a unique temporary database identifier with `-uitest-session`. The database tests use synthetic tabs and a temporary directory or an in-memory container. The tab UI test closes and reopens a pin, adds a tab and switches back through the list.
- The Debug argument `-uitest-scripts` loads an offline counter at a simulated HTTPS address. It exposes the script setting without granting device permissions. Test the site choice, reload and confirm the counter changes. Ordinary and blocked website forms also run in isolated WebKit tests. Add `-uitest-script-save-failure` to fail the first change and verify the temporary block, quit warning and retry. A delayed writer checks that reload and quit wait for site settings. A simulated history decision checks recovery after a settings read fails. Simulated loads skip the response callback on the tested WebKit build, so the redirect test supplies a second site's synthetic response directly to the engine’s response policy.
- The Debug argument `-uitest-panels` loads an offline form after the local article and presents a synthetic website alert. Add `-uitest-embedded-form` to repeat inside a frame, or `-uitest-opposite-page` to paint the page white in dark mode and black in light mode and measure the message above it. The test edits a field, cancels an address change and then confirms the second attempt through the navigation delegate. Add `-uitest-external-callback` to show a fixed app return consent question instead, or `-uitest-app-link` for a fixed question to open another app followed by its paused notice. The fixture contains no callback URL, code or application and never opens a handler.
- In the offline Chromium fixture, click the document before opening Downloads. Check that Escape closes the popover and leaves the same page open.
- Download tests use a fake transport, temporary local files and a replacement for Preview. They verify macOS quarantine on disk without opening a document. For generated files, verify origin and port matching, one-time confirmation, cancellation and refusal after the download owner changes. Confirm that a generated PDF cannot automatically open or replay. Check that cancelling active and paused transfers removes incomplete files, their rows remain until removal, rate samples reset on restart, and a handoff to Downloads preserves the page. Exercise half-second bursts, delayed samples, true stalls and counter resets. Check that Download Again creates a separate row, an expired native token cannot resume another transfer and removing a receipt preserves the file and other spaces’ entries. Launch with `-preview-arrival` and an offline page whose title says `play one`, `play 3` or `play fail` to see a download from start to end. Run it with the sidebar visible and hidden, including Reduce Motion. Check that the notice disappears while the transfer continues. For trusted sites, check another port and space, a failed read and save, a full list, a disguised program, a repeated reload and an answer for a page that is gone. Offline test launches save to a temporary folder. Keep the popover open through a retry and removal to check that it grows from one row to two and shrinks again. With three entries, scroll to the saved file and check that the header stays in place.
- Autoplay tests use the bundled muted video in an isolated WebKit page. They revoke a saved grant, keep a draft, switch the address in the same document, and ask old and new media elements to play from an independent page timer. The test driver also supplies a playback gesture. Repeat with a failed settings write and verify the ordinary saved removal on reopening.
- Tests never open a real website. Additional saved pages come from `Fixtures`. Use `WKWebView.loadSimulatedRequest(_:response:responseData:)` to supply a response under a reserved example address.
- In Debug, `-uitest-fullscreen` opens a simulated gallery. Its button becomes available only after WebKit rejects a request without user interaction. Check the top page, port, missing transport evidence warning and both exits. The page tries to cancel Escape. Add `-uitest-long-site` for the long host. Only the native notice is captured in the separate window. Its left inset supplies the background sample because the center can contain text. No TLS trust is simulated. Unit tests check HTTP rejection, device grants, mutual exclusion with file selection and cleanup after a crash or close.
- `-uitest-chromium unsent` opens a page that asks before you leave. Click it, reload and try both answers. Add `-uitest-signin` to `-uitest-sidebar -uitest-question` for the name and password question. Test a real challenge with a local HTTPS server and a disposable password: wrong then right, Cancel, and a protected picture inside an open page, which must stay silent.
- In Debug, `-uitest-chromium fullscreen` opens the same kind of gallery in the real Chromium engine. Click it, check the site and the page’s size, then return once with Escape and once with the button. The page must return to its tab at its earlier size, and no window may remain.
- `-uitest-chromium reading` opens a page for assistive apps, with a region, a heading, a field, a frame and a button far below. Find each by name from outside Plume, run the audit and press Book. Then try VoiceOver by hand: its rotor lists headings, links and regions.
- Saved logins use a made-up sign-in page: `-uitest-chromium login` in Chromium and `-uitest-login` in WebKit. Both check that a search field offers nothing, then sign in, save, sign out and fill with the arrow keys and Return. Unit tests run the same field rules over a set of sign-in, sign-up, card and code forms, compare Chromium’s copy with WebKit’s, and cover other sites, damaged files and refusals. They use a software key. Check Touch ID by hand in a Release build with a throwaway login.
- Work sign-in and the move between keychains use pretend servers’ answers and pretend keychains in unit tests, including interrupted moves, locked keychains, a lost mark and a deletion that reaches both keychains. Check a real certificate, a Kerberos ticket and the move of an installed release by hand. Use disposable data and launch the signed release at least three times, because the earlier copy goes at the second launch and a Debug build never moves anything. Never import a test certificate into the owner’s keychain.
- After changing a question, run AnswerDelayTests, PagePanelTests and WindowLayoutTests. They check that agreeing waits in every appearance and that a page away in full screen is still covered. UI tests call `waitUntilReady()` before they click a button that agrees.
- After changing shortcuts, run SettingsTests, WebsiteStorageTests and ChromiumCallTests. Pages must see Command-D first in both engines, and never Command-L.
- Passkeys use a made-up page: `-uitest-chromium passkey` in Chromium and `-uitest-passkey` in WebKit. It creates one, signs in and checks the signature with Web Crypto. Unit tests also check ML-DSA-65, the signed bytes, shared domain suffixes, refusals, malformed requests and sealed keys, and compare both copies of the page function. They use a software key. Check Touch ID by hand in a Release build with a test site that keeps no account.
- Protected playback uses `-uitest-chromium playback`, a made-up page that asks for Widevine as it starts. The engine tests also ask from a frame and for Clear Key, and check that the page sees Chromium’s own answers. The UI tests make each choice, and repeat the card in Spanish at the smallest window size. They prove that Chromium still refuses. Check a real service by hand, with an account that belongs to the tester.
- Never a real account, password, address book or history in a test or a fixture.

### Which build shares your data

An app’s identifier decides which data it opens, not the folder it was built in. A second copy of the source therefore protects nothing by itself.

| Scheme and action | Configuration | Identifier | Data |
|---|---|---|---|
| Plume, Run and Test | Debug | Ends in `.debug` | Its own. Browsing stays in memory |
| Plume, Profile and Archive | Release | Plume’s own | The same as an installed Plume |
| Plume App Store, Test | Debug | Ends in `.debug` | Its own |
| Plume App Store, Run, Profile and Archive | Release | Plume’s own | The same as an installed Plume |

Look before you start a Release build:

```bash
xcodebuild -project Plume.xcodeproj -scheme "Plume App Store" -configuration Release -showBuildSettings | grep -E " (PRODUCT_BUNDLE_IDENTIFIER|CODE_SIGN_ENTITLEMENTS|CONFIGURATION) ="
```

Then check the finished app with `codesign --display --entitlements - <app>`. Quit the installed Plume first, or better, test on another account or device. Automated tests never use a Release build with Plume’s own identifier.

Another identifier separates the data but also changes what works: the image helper on iPhone and iPad answers only to the app it was built for, the Keychain and iCloud need their own profile, and the engine and its services check for the same team. Results about sync, saved logins, sign-ins from other apps or the services count only from a properly signed build on a test account.

### What tests can't cover

Review animation, glass and physical trackpad gestures on the target display. Use offline pages for performance and energy measurements. Record the method and untested conditions in the private task review. Offline fixtures cannot establish compatibility with every live site.

The Debug-only `-uitest-sleep` argument shortens the idle interval to one second. The wake test waits for an asleep row, selects it and verifies the pinned article. The idle unit test waits for the scheduled task with `TabsModel.waitForIdleCheck(_:)` in Debug before counting checks. Simulated website restoration takes an explicit HTML fixture.

### Local data

The Debug argument `-uitest-upload` loads a fixed offline file control. Its receipt can cross the center of a resized window. Check the appearance of the sidebar and the document separately in their leading margins. The simulated response has no server certificate. The fixture supplies test trust only for this document in an in-memory view and blocks further navigation. Its content security policy prevents network requests. The UI test gives the system picker a temporary directory with two synthetic files, checks the receiving site, cancels, then selects a generated file by name. The page checks the name prefix, exact bytes and count after Share. Only the resulting page is captured. System picker contents can be private. Separate unit tests use actual frames from WebKit, synthetic selections and a counter for scope release.

Use `-uitest-permission -uitest-location` for an offline location question in Plume Debug. Add `-uitest-location-leave` to check that Escape stays on the page without saving a denial. To simulate a previous choice instead, launch with `-uitest-saved-location` and look up birds.example in Window → Location Access. The tests never request a position. Unit tests use a controlled clock, a fake writer and a temporary directory. UI tests check that the page stays after a reset and its indicator goes. A separate local WebKit test checks that ending access keeps the same document open.

Picker tests create both a symbolic link and a Finder alias to a disposable file. They verify the alias is a regular file, then check that either kind of link cancels the entire selection, even alongside a valid file.

The quit test advances the clock during a history write. An expired choice must disappear from the store or trigger the save error before termination.

The expiry test loads a saved day grant and verifies access before advancing the test clock to two seconds before expiry. The real timer must end access once, within the deadline and without a new request.

The offline location delegate test collects actual main and embedded frames from a simulated page and checks that Plume refuses WebKit’s own requests without a question. The location tests for both engines use `FixturePosition`, a made-up place in the Pacific, and in Chromium a disposable saved profile. A real offline page asks from a frame and from its main document, watches, and loses its access. WebKit reports a page as hidden unless its window is on screen, so that test shows a small window. Another test checks that both engines run the same function. No test starts Core Location, and interface tests use the same place.

The Debug flag `-uitest-history-failure` sends a single synthetic visit to an unavailable store. The warning must leave the offline page and keyboard available in light and dark. No visited page is collected. The separate relaunch test uses one dedicated Debug Keychain item so the two processes can open the same disposable tab store.

Ordinary storage tests use a process-only random key. A separate Mac Keychain test creates and removes a uniquely named synthetic item. Tests inspect fresh temporary store files, including the write-ahead log, and exported bytes for known words and image data. They exercise a wrong key, altered fields, a failed upgrade, a damaged backup and recovery. Simulated WebKit loads check which completions qualify for recording.

Edit a closed pin in both appearances. Verify Cancel, Save, Reset and the shelf label without loading a site. SyncTests checks earlier formats, independent edits, resets, backup exclusions, malformed records and rollback. On each platform, check that the original device can upgrade an existing 32 × 32 thumbnail to 112 × 112 or 192 × 192 pixels. Verify the closed pin after relaunch, Large icons with Strong magnification, and a full collection that keeps all its pins without repeated uploads. Run WebsitePictureTests for the isolated helper. On the iOS simulator use the Debug identifier bound in the image extension so the helper can launch.

Offline UI checks cover closing and quitting with closed pins, link actions, the hover close target, permission switches and scripted local HTML in a full tab. Check state across tab switches, folder controls, reload, close and exclusion from saved sessions. The retry tests below inspect the saved snapshot before the final pin-only shutdown. Temporary stores exercise the previous tab schema, a new database connection after migration, a queued save during quit and a backup round trip. An in-memory relaunch test changes the active destination during the last history write and fails the first tab save. Both tabs and the new destination must return after the retry. A separate test commits another address during a retry and fails its first save. Expect four attempts and the new address on relaunch. A search test writes 100,000 synthetic visits, checks hits at both ends and times seven full misses. The median must be less than 50 ms. Backups and deletion tests include synthetic image bytes. Never point these tests at an installed database.

### Offline screens

Run Plume on My Mac and choose Debug → Test Screens. Select a state, switch appearance or press Replay for a fresh document. All drawings shows every default page’s drawing at once. The Camera sample places a drawing under the prompt so you can compare glass over several colors. It never opens the camera. The sample controls use isolated memory and reserved hosts. They never launch a device request, open a real destination or save what you type. A simulated Mac denial demonstrates the difference between granting the website permission and a device becoming active. The operating system owns its actual dialogs. Test real device access separately with permission. Release omits the gallery.

### Menus and shortcuts · 4.5

Open every menu with the offline article. Switch the pin shortcut, reset it and verify protected keys with the document focused. Check tab undo, redo, a changed destination and an unsent address. Repeat in both appearances and with an alternate keyboard layout.

### Private tabs and hardened browsing

Hold the Home Screen icon with Plume closed and with a window in the background. Choose each command. On iPad check that only one scene responds. Check that returning to private browsing still requires the device owner after leaving the app.

Exercise New tab in the address strip, then drag it farther and reverse. Continue past the split threshold and check that the private tab opens alone. Test a tap, hold, drag and cancellation on the plus in All tabs. Return to an earlier private session with a page open, check the lock after backgrounding and verify that the ordinary tab is unchanged. Check both directions of the strip on iPhone Duo and the sidebar space menu on iPad.

Run HardeningTests and PrivateSessionTests on both Mac schemes and the touch destinations. Change one space, a private session and All websites in turn. Check that a separate space keeps its choice, stale history fails, site exceptions remain temporary and a changed or removed sealed value cannot turn protection off. Verify the old Mac fallback separately.

### Private window boundaries

A disappearing file during enumeration restarts the entire Debug sandbox audit up to twice. A missing root, repeated disappearance, unreadable file or marker fails the audit. A fixture deliberately splits the marker across two reads in UTF-8 and both UTF-16 byte orders.

The hosted test opens a synthetic marker as an offline title, body and destination, closes its private session and scans regular files and names in Plume Debug's sandbox, including hidden folders, packages and saved state. It refuses a different container, skips links, scans overlapping chunks for UTF-8 and UTF-16, and reports incomplete reads without disclosing paths. This cannot identify encrypted or compressed records. Independently check cookie isolation, missing recorders and the private scene after relaunch. UI tests open another window, type a saved address, hide the sidebar, inspect suggestions and reopen.

### Incoming links and system sign-in

Cover hostile authorities, non-web schemes, HTTP upgrade, callback scheme and HTTPS host and path matching with synthetic addresses. The sign-in preview has an offline article and no system request. With explicit user approval check both default schemes from Mail and Messages, cold launch and warm delivery, overlapping sessions, cancellation and an ephemeral return. No automated test changes the default browser.

For a sign-in that ends at a local port, run LoopbackReturnTests, BrowserAuthenticationTests, ExternalLinksTests and the local sign-in cases in BrowserUITests. They cover changed ports, paths and states, repeated values, a refusal, a silent app, a closed page, a space that proxies local addresses, and a redirect that arrives while a page still loads in each engine. A withdrawn system request must be confirmed exactly once, or macOS holds back the next one. The tests can’t accept connections, so they replace the last step. After a change to that step, sign in once from a real developer tool.

### Encryption and private compatibility

Reject 128- and 192-bit local keys. Open existing AES-256-GCM data, verify fresh seals, swapped fields and tamper rejection. Check the suggestion configuration without sending a phrase. Verify negotiated key exchange separately only where observable. For private sessions use a scripted offline page and verify a temporary block cannot affect another window. Keep the missing-policy denial case. Test explicit downloads separately from the no-trace scan. Check partial cleanup, quarantine, no automatic Preview and no archive.

### Stored authority

Verify that all restore entry points refuse plaintext, including previously supported JSON. Preserve both the source and target after a failed import. Check that a populated store without a verified identity cannot initialize a fresh key.

Try a legacy plaintext location grant, a changed tag and a grant from a different profile. The legacy case must require a fresh choice. The others must fail closed. Swap ciphertext across the backup, receipt, link and location purposes. Reject each substitution, invalid route preference types and oversized values before moving a link.

### Speed comparisons

The launch metric under automation includes runner overhead. Record that series separately in Xcode. The library workload saves seven samples for an encrypted search. The page workload loads thirty simulated documents, checks an excluded form, and keeps one destination asleep during five searches. Both record raw intervals and spread without page text. The provisional thresholds catch gross regressions. Establish comparative baselines only from repeatable runs on the same machine. Follow <doc:Performance> for Release timing and paired battery runs.

### Optional iCloud sync

Check the first five accents with a legacy record, then add a custom color on one device and an emoji on another. Confirm the version 4 merge keeps both. Reject an invalid mark, an earlier format carrying new fields and a downgrade after reset. Check the space button, sidebar and editor in both appearances. Confirm private browsing still shows the masks.

Use the fake private record for offline additions, deletions, conflicting edits, changed accounts, invalid addresses and size checks. Test nested failures against the requested record ID, missing zones, user resets, old checkpoints and independent environment consent. Verify a failed upgrade retries as a first comparison, an untagged copy still binds the account and a missing acknowledged copy pauses. Exercise one-switch opt-in after upgrade, cancellation and the accessibility audit in both appearances. The two-Mac check in <doc:SyncFlow> is separate.

Run the WebKit call test in PageEngineTests with real offline frames and simulated permission decisions. SitePanelUITests.webKitCall uses a model without devices. Check that closing the tab releases access and that a hidden page cannot acquire a new grant. These tests do not exercise the system display picker.

### Chromium fixture

Run SafeBrowsingTests with synthetic credentials and replies only. Check public address expressions, private address exclusions, four-byte prefixes, full-hash matches, errors, credential placement and per-space proxy choices. Include Google’s own address examples, shared suffixes, deep percent-encoding, IPv6 forms and more than 16 checks at once. Exercise unavailable checks without visiting malicious sites or sending a real key. Run ProxyKillSwitchTests with both engines. Confirm a protected page cannot create a peer connection, then compare the direct offline offer. These checks cannot verify a live ICE route.

The shared Run action debugs Plume and leaves XPC services to launch normally. Keep `debugXPCServices` set to `NO`. Following the engine launcher through `execv` with LLDB can stop the signed Chromium process in dyld before its first instruction in `main`. For engine breakpoints, attach to Plume Engine after startup.

Check this with Run in Xcode, since a command-line build alone misses the debugger handoff. Use an isolated test profile with Chromium as the space default and the proxy off. Keep Debug executable enabled. Verify the first page renders, then close the last Chromium tab, wait for the engine to exit and open another. Repeat with an isolated Release configuration and a local test page.

Run ChromiumTests, DeviceStatusTests and the SitePanelUITests screenConsent case. DeviceStatusTests runs the bundled status script against pretend devices. The `/blank-frames` fixture adds frames without an address while the page receives clicks and keys. It reports that it’s ready only after it has drawn, because Chromium drops earlier input. The scenarios with pretend devices live in `ChromiumDeviceTests`. They are only compiled for a Debug host with the separate `.offlineaudit.debug` suffix, because only its engine asks Chromium for simulated devices. Any other build leaves them out instead of passing or skipping them. Run them with `xcodebuild test -scheme Plume PLUME_BUNDLE_SUFFIX=.offlineaudit.debug -only-testing:PlumeTests/ChromiumDeviceTests` and record that run separately. The same host can run `ProxyServerTests`, which follows real requests to a small proxy and a website on this Mac. It asks for an HTTPS page at a name below `localhost`, because macOS never sends `localhost` itself through a proxy. Plume’s sandbox refuses to be a server, so add `ENABLE_INCOMING_NETWORK_CONNECTIONS=YES` to that one command and never to the project. The internal audio document checks the Chromium switch before invoking getUserMedia. Verify a live audio-only track, input enumeration and release. The next scenario opens the `/devices` fixture in a disposable saved profile. It checks that a stopped microphone test leaves the microphone’s status only, and changes between microphone and camera forty times, stopping the old one at a different moment each time. The system can still request microphone consent. Warn the operator first. Normal Debug checks that this fixture refuses to start without simulated devices. The Debug engine serves a fixed in-memory WebRTC page on a reserved invalid host. It creates an audio and video offer and answer without ICE gathering. The test supplies simulated trust and denies the display request. The visible question uses a fake page with no capture devices. Verify that Escape declines, Share once shows the site and screen symbol, Command-S hides the indicator, and closing the tab removes it after reopening the sidebar. Check a microphone grant across tab changes, history updates, reload and same-site and cross-site document replacement. Verify that stale permission replies cannot restore access. These fixtures cannot establish hardware access, macOS consent or compatibility with a live provider.

Run ChromiumCallTests after changing the engine’s messages, launch or navigation events. It reads the engine’s own scheduling priority from a fixed page, covers and uncovers a window, changes one square per frame and looks for each in the shown surface, and checks that a script address change keeps the document while a visit replaces it. It also checks refused full screen, unsent pages, pointer images, quick drags inside a page, files dropped as private copies, drops and file pickers beside an embedded website, what a dragged item may hold, whole-document PDFs, menus, text from AutoFill, the page language, the frame rate, and what assistive apps can read and press. It also starts an engine with a test-signed certificate list and requires its answer before the wait for it ends. Run SecurityListTests for signers, routes, refused answers and retries. Run PageOutlineTests for loops, repeated parts, too many frames, oversized descriptions and scrolled places. A drag to Finder needs a real pointer. Try it by hand, and drop a file on a page that shows its drop area only while something is over it. An accessibility audit doesn’t replace trying VoiceOver on a real page. These tests use no network or devices. Listen to a real call as well. A priority check cannot hear audio.

BrowserUITests uses a fixed Debug-only loopback response served by CEF, with no listening socket. A form submission exercises the page surface, mouse, keyboard and HTTP script denial. It grants no HTTPS trust or device access. ChromiumTests checks routing, temporary blocks, malformed messages and transport errors.

### Update verification

Run UpdateTests, ProtectionTests and ChromiumTests plus the offline AgentTools/test_chromium.py checks. Test both signatures independently, replacement keys, replay with and without a Chromium decision, impossible dates and versions, links and pipes in the installer’s folder, changed bytes, invalid destinations and proxy denial. Check that an existing staging file, truncated input, excess bytes and a changed digest prevent installation. Test a sandbox-created download and a Gatekeeper denial on disposable copies. Compile the installer separately with AgentTools/compile-updater. Distribution requires a clean-account install and upgrade test using authorized personal signing. See AgentTools/Releases.md.

After changing `AgentTools/ReleaseSigner`, sign a stand-in archive with throwaway seeds and read the feed with the previous version’s code too.

Run `AppUITests/about(appearance:)`, `AppUITests/aboutDownload()` and `AppUITests/aboutReady()` for an offline retry, keyboard close, both appearances, Spanish progress, a missed installation, cancelled and confirmed restart, and accessibility. Confirm that a signed update in a disposable account reaches the helper through Launch Services. Check that its launch returns while the parent is alive, then verify the installed and retired builds. Direct invocation alone does not exercise this handshake. Cancel quit at a download prompt and check that the windows stay visible. Relaunch before replacement and check for the incomplete-install explanation.
