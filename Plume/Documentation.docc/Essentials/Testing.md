# Testing

What is tested, with what, and how tests stay away from the owner's real browsing.

## Overview

A feature is finished when its tests would notice it breaking. Plume has two kinds, both written with **Swift Testing**:

| | Unit tests | UI tests |
|---|---|---|
| Folder | `PlumeTests/<Flow>/` | `PlumeUITests/<Flow>UITests.swift` |
| Test | Models, data, services, rules, and WebKit behavior | What a person does: click, type, use the keyboard, see the result |
| Uses | `@testable import Plume`, the flow's fakes | `XCUIAutomation`, the running app |
| Run with | `tools/step check`, as often as you like | `tools/step check-ui`, once the step is ready |

Apple now supports UI tests in Swift Testing: `@MainActor` suites with `@Test`, `#expect` and `XCUIApplication`. Don't write new `XCTestCase`
classes. The one exception is performance tests that need `measure`, such as `XCTApplicationLaunchMetric`: those stay in XCTest.
Read Apple's `modernize-tests` skill before writing the first test of a session.

### What the guard requires

- A flow with code in `Models` has tests in `PlumeTests/<Flow>/`. Code in `Utilities` has tests in `PlumeTests/Utilities/`.
- A flow with a main view has `PlumeUITests/<Flow>UITests.swift`, and that file runs `performAccessibilityAudit`.
- Verify every result against the current step, source tree and selected suites. An empty run or a missing selected UI suite fails.

### Test schedule

Run all unit tests every step, including tests for relevant security changes. Run affected UI suites with keyboard and accessibility coverage. Count from the start of each phase in plan order, including inserted steps. Every fourth step and phase close require the full UI suite.

The guard can select complete suites for mapped local view changes. It includes the app suite and related flows. Shared UI, security boundaries, build or test infrastructure, missing mappings and uncertain impact require all UI tests. An interrupted or failed run requires a complete pass, even after edits. Deferred automation also needs a full pass. A blocked run cannot erase a failure or grant visual approval.

Keep signing settings, privacy checks, folder checks and lint on every step. Build both Release apps and check their signed protections for security changes, uncertain scope and phase close. Build DocC with warnings as errors when documentation or documented declarations change and at phase close. The guard treats source changes as potential declaration changes. Follow any stricter step requirements. Record what actually ran. Reopen references for each step and after a summary. Search Xcode documentation every step.

The guard can't tell a good test from an empty one. The reviewer does.

### Unit tests

- Cover what can go wrong, not only the happy path: empty, very long, cancelled, failed, twice in a row.
- Use `@Test(arguments:)` for the same check over many inputs, such as hostile addresses and file names.
- Every attack named in a step's **Security** line becomes a test.
- When fixing a bug, write the test first and watch it fail.
- Tests run at the same time: no shared state, no fixed waits. Wait for the event. Give each independent action its own deadline so earlier actions cannot consume its time under a sanitizer.
- The copy Xcode runs unit tests in has two extra sandbox exceptions that Xcode adds itself: it can read the whole disk and talk to the test system.
  So a unit test can prove that Plume can't *write* outside its container, not that it can't *read* there. A normal build has neither exception.

For ordinary navigation and Instant Back, load offline pages with open and closed shadow roots, a page above the element limit and a simple control page. A detached view cannot show a leave question, so only the control page may proceed. Cancel the simulated request after inspecting the decision.

### Sidebar checks

Use Control-Command-S on the offline sidebar fixture and move to the left edge. Compare the vertical centers of the three standard window buttons with the sidebar toggle on launch, during hover and after the shortcut restores the column. Open a second window and close it. Check all three original controls for alignment, separation and hit testing. Click the expected close position. A separate test reattaches the header and verifies the original buttons survive. Check that hover preserves the page frame. The hosted layout test follows a real offline document through seven widths in both directions, with the ordinary script policy and with scripts off. Verify the viewport edges and center, draft, location, hit testing and absence of a picture. A separate test checks rapid reversals. Check the rendered article title and illustration as well as the frame. Use a page with a field created by a script and measure its CSS viewport at seven widths. Confirm that it stays awake. Measure movement in the running app, including the last visible frame after fitting the column. A standalone view can have different script settings. The offscreen layout test also checks that a question preserves the entire document frame, excludes the page from accessible navigation and intercepts clicks in the middle and at all four corners. Restore the fixed column and check the original width. Click Hide Sidebar and move directly to the edge without crossing the page first. The panel must open after the same pause. Check both presentations with the accessibility audit and click the floating close button in the test window. Try Command-L with `-uitest-navigation` to see a change of authority without contacting a server. Use `-uitest-hidden` with `-uitest-permission` for a pending request. Its decision buttons must remain still when a pointer approaches the edge. Add `-uitest-question` to `-uitest-sidebar` to see a simulated leave warning over the illustrated document.


Use the window attachment for layout and the display check in <doc:Look> for glass. Never attach a desktop capture.

Launch Plume Debug with `-uitest-sidebar` for an offline space containing closed and sleeping pins and related pages. The simulated article has no server trust, so its address shows the warning. Add `-uitest-many-tabs` for 300 destinations including an oversized title. An offline WebKit test supplies a title with a direction override and an inline PNG. Check that the title is clean and the image bounded. The mouse test reorders a child, crosses the pin boundary and closes a new tab without losing the original article. The keyboard test selects the next row and scrolls to the sixtieth tab. The performance attachment includes automation time. Pinning and unpinning the offscreen selection must reveal the same page in the pinned group and then at the end of the list. The quit warning must hide the tabs and Downloads from accessibility until cancellation. A separate Downloads test opens the empty list in both appearances, checks accessibility and dismisses it with Escape.

### Window checks

An offscreen browser window test resizes a simulated document 60 times, verifies the original page stays mounted and checks that a question intercepts hits until dismissal completes. It records the time spent in native layout.

Open Plume Debug with `-uitest-resize` to load a simulated article with 8,000 decorative tiles. Drag the lower-right corner. The visible scroll area should follow the top, trailing and bottom edges. The web document itself extends below the window. Enter and exit full screen and check that the smaller size returns. The attachment includes the gesture and automation overhead. For Spanish, launch Debug with `-AppleLanguages (es) -AppleLocale es_MX -uitest-permission`. Escape must deny the simulated request. The fake page holds its label in a document view so a disabled field style never compounds the browser’s dimming. After a location reset, retry opens a new document and must ask again. Deny that new request before checking the page content.

### UI tests

- Test the few things the owner would miss at once if they broke: open a site, switch tabs, close a tab, use Command-T, go back.
- Find controls by their accessibility name or identifier, never by position.
- Include the keyboard path, and run the accessibility audit on each screen in light and dark. Ignore an audit finding only with a written reason.
  One is always ignored, through `isSystemContainer(_:)`: the nameless group that SwiftUI itself puts around a window's content.
- Attach a screenshot when it helps. A picture still needs a person: UI tests don't prove that something looks right.
- With Plume's protections on, UI tests load only when the app and the tests are signed by the same team. If the test bundle "couldn't be loaded",
  fix the signing. Never weaken the app for a test.
- Xcode records the whole screen during UI tests unless told not to. The shared scheme turns that off, because other windows are private. A test
  attaches only Plume's own window. Create the app with `freshPlume(in:)`, which also works around what breaks without the recording.
- For light and dark, `freshPlume(in:)` passes `-uitest-appearance`, and Plume Debug changes only its own windows. Don't use
  `XCUIDevice.shared.appearance`: it switches the owner's whole Mac. Check the picture with `matches(_:sampleLeadingPadding:)`, so a dark test can't look at a light window.
  The notebook status can cross the middle of the window. Sample the sidebar and page backgrounds in their leading margins before and after blocking JavaScript.
- They move the pointer and type on the owner's Mac. Say so before running them, and run them once per step, not after every edit.
  macOS may ask the owner to allow it the first time.

### Deep checks

`tools/step check-deep` runs the unit tests twice more, with the Thread Sanitizer and the Address Sanitizer. It is slower, so it's required at the last step
of each phase, and wise after any work on concurrency.

### Keep real browsing out of tests

- Check all architectures in the app executable and verify the running process uses signed pointers. For Release, run `lipo -archs` on the executable in `Contents/MacOS` and expect only `arm64 arm64e`.
- The **Debug** build is a separate app, "Plume Debug", with its own bundle identifier, so it has its own sandbox, cookies and history. Debug browsing uses memory. Profile tests use fresh random identifiers and synthetic cookies in this sandbox. They remove only their own stores.
  Tests run only there. The **Release** build is the owner's browser.
- Browser model tests and previews use a fake page. The keyboard navigation test selects a Debug-only fake with `-uitest-navigation` and checks the displayed site and reload count. The failure test uses `-uitest-page-failure` to fail once, verify that progress disappears and require a successful retry of the article in the same window. Add `-uitest-offline`, `-uitest-unreachable`, `-uitest-certificate` or `-uitest-terminated` for a specific recovery screen. Use `-uitest-webkit-update` to display the relaunch notice. The recovery test checks its presence and audits contrast in light and dark appearances. The video test passes a silent, generated three-second clip from the UI bundle to a Debug simulated response. It starts playback, checks the window expands and exits by click and Escape. The article test uses WebKit itself. It loads the built-in offline article in a fresh in-memory store with no extensions, account access or restored windows. Debug windows use an in-memory tab store unless the relaunch test supplies a unique temporary database identifier with `-uitest-session`. The database tests use synthetic tabs and a temporary directory or an in-memory container. The tab UI test closes and reopens a pin, adds a tab and switches back through the list.
- The Debug argument `-uitest-scripts` loads an offline counter at a simulated HTTPS address. It exposes the script setting without granting device permissions. Test the site choice, reload and confirm the counter changes. Ordinary and blocked website forms also run in isolated WebKit tests. Add `-uitest-script-save-failure` to fail the first change and verify the temporary block, quit warning and retry. A delayed writer checks that reload and quit wait for site settings. A simulated history decision checks recovery after a settings read fails. Simulated loads skip the response callback on the tested WebKit build, so the redirect test supplies a second site's synthetic response directly to the engine’s response policy.
- The Debug argument `-uitest-panels` loads an offline form after the local article and presents a synthetic website alert. The test edits a field, cancels an address change and then confirms the second attempt through the navigation delegate.
- Download tests use a fake transport, temporary local files and a replacement for Preview. They verify macOS quarantine on disk without opening a document.
- Tests never open a real website. Additional saved pages come from `Fixtures`. Use `WKWebView.loadSimulatedRequest(_:response:responseData:)` to supply a response under a reserved example address.
- In Debug, `-uitest-fullscreen` opens a simulated gallery. Its button becomes available only after WebKit rejects a request without user interaction. Check the top page, port, missing transport evidence warning and both exits. The page tries to cancel Escape. Add `-uitest-long-site` for the long host. Only the native notice is captured in the separate window. Its left inset supplies the background sample because the center can contain text. No TLS trust is simulated. Unit tests check HTTP rejection, device grants, mutual exclusion with file selection and cleanup after a crash or close.
- Never a real account, password, address book or history in a test or a fixture.

### What tests can't cover

Animation feel, glass over a real wallpaper, trackpad gestures, real sites, and battery use. Those are checked by hand, measured with
`xctrace`, or approved by the owner. Say which in the step card.

The Debug-only `-uitest-sleep` argument shortens the idle interval to one second. The wake test waits for an asleep row, selects it and verifies the pinned article. The idle unit test waits for the scheduled task with ``TabsModel/waitForIdleCheck(_:)`` before counting checks. Simulated website restoration takes an explicit HTML fixture.

### Local data

The Debug argument `-uitest-upload` loads a fixed offline file control. Its receipt can cross the center of a resized window. Check the appearance of the sidebar and the document separately in their leading margins. The simulated response has no server certificate. The fixture supplies test trust only for this document in an in-memory view and blocks further navigation. Its content security policy prevents network requests. The UI test gives the system picker a temporary directory with two synthetic files, checks the receiving site, cancels, then selects a generated file by name. The page checks the name prefix, exact bytes and count after Share. Only the resulting page is captured. System picker contents can be private. Separate unit tests use actual frames from WebKit, synthetic selections and a counter for scope release.

Use `-uitest-permission -uitest-location` for an offline location question in Plume Debug. Add `-uitest-location-leave` to check that Escape stays on the page without saving a denial. To simulate a previous choice instead, launch with `-uitest-saved-location` and look up birds.example in Window → Location Access on macOS 27. The tests never request a position. Unit tests use a controlled clock, a fake writer and a temporary directory. The mounted test page shares the engine’s close and recovery action. UI tests check that the page disappears and only Try again reopens it. A separate local WebKit test checks that revocation releases the view.

Picker tests create both a symbolic link and a Finder alias to a disposable file. They verify the alias is a regular file, then check that either kind of link cancels the entire selection, even alongside a valid file.

The quit test advances the clock during a history write. An expired choice must disappear from the store or trigger the save error before termination.

The expiry test loads a saved day grant and verifies access before advancing the test clock to two seconds before expiry. The real timer must end access once, within the deadline and without a new request.

The offline location delegate test collects actual main and embedded frames from a simulated page. It supplies trust and a permission presenter in the test, invokes the delegate directly and starts navigation before one reply. The test never calls the website location API.

The Debug flag `-uitest-history-failure` sends a single synthetic visit to an unavailable store. The warning must leave the offline page and keyboard available in light and dark. No visited page is collected. The separate relaunch test uses one dedicated Debug Keychain item so the two processes can open the same disposable tab store.

Ordinary storage tests use a process-only random key. A separate Mac Keychain test creates and removes a uniquely named synthetic item. Tests inspect fresh temporary store files, including the write-ahead log, and exported bytes for known words and image data. They exercise a wrong key, altered fields, a failed upgrade, a damaged backup and recovery. Simulated WebKit loads check which completions qualify for recording.

Temporary stores exercise the previous tab schema, a new database connection after migration, a queued save during quit and a backup round trip. An in-memory relaunch test changes the active destination during the last history write and fails the first tab save. Both tabs and the new destination must return after the retry. A separate test commits another address during a retry and fails its first save. Expect four attempts and the new address on relaunch. A search test writes 100,000 synthetic visits, checks hits at both ends and times seven full misses. The median must be less than 50 ms. Backups and deletion tests include synthetic image bytes. Never point these tests at an installed database.
