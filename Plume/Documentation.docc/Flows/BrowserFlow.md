# Browser

Each tab opens a local article or a restored HTTPS address.

## Overview

The article works offline in light and dark. Command-N opens a separate copy. Command-W closes the current window.

### Navigation

The address and navigation controls live in the sidebar. It can sit beside the document, hide or float above it. See <doc:TabsFlow>. The resting field identifies the committed host. While typing, the verified identity stays separate from the draft. An insecure connection retains its warning. Navigation controls stay disabled until the first document finishes so Stop cannot interrupt startup. Press Command-L to focus the address field and select the full committed web address. Return submits it and Escape clears the draft. Only submission runs ``AddressInput``. It upgrades typed HTTP addresses to HTTPS and sends search words to Google as one query item. International dots in domain names count as address separators. A localhost address stays local even when a query or fragment follows the host directly. There are no suggestions or requests while typing.

Option-Command-Left and Option-Command-Right move through history. WebKit also handles two-finger swipes. Moving between sections of one document updates the address without starting a progress indicator. Only a provisional navigation starts tracking a new load. A completed HTTPS load can add an ordinary visit through the app. See <doc:LibraryFlow>. Command-R reloads. Command-period stops a load without reporting a network failure on an open page. ``LoadProgress`` observes the fraction loaded, while ``LoadControl`` observes only whether a load is running.

``SiteIdentity`` shows the committed host and explicit port separately from the draft. Hover over the site to read the full address. During a provisional load the previous site remains visible. A rejected input or failed request shows a message without substituting the requested site for the current one.

When the sidebar is hidden, a change of site or transport trust shows a native site label for three seconds. The label stays above a permission question, website message or new tab offer until the decision ends. It uses the committed address even when an edit is pending.

### Requests from a website

``PagePanels`` keeps one new tab offer at a time. Allow pop-ups in this tab enables Open tab for the requesting site in this live tab. Each opening needs a separate click. Block this site’s pop-ups withdraws that choice. The new page starts at the checked HTTPS destination with ordinary browser controls.

Website messages show the committed site separately from the plain text. Long authorities show their ending and reveal the full name on hover. The native question floats over the upper left of the selected document. A shield blocks page interaction and hides the document from accessibility during the decision and briefly after dismissal. A mounted web view conforms to ``ShieldedPage``. While shielded, it exposes no accessible children. Once released, AppKit supplies the current children and reading order. Other page views hide while shielded. Its actions keep their final positions throughout presentation. The draft stays visible beneath the dimming layer. The 180 ms click shield outlasts the 100 ms backdrop fade. Shift-Command-O acknowledges a message or submits a reply. Escape declines a question. The browser declines additional messages during a question and for five seconds afterward. Ordinary HTTPS sites can run JavaScript subject to the space’s site rules. See <doc:SitePanelFlow>.

Before navigating away from a website outside a form submission, Plume checks for common editable controls, embedded content and web components in an isolated world. Instant Back uses the same check. Plume never reads field values. On macOS 26 a closed component can escape detection. Even an untouched form may trigger a warning. Escape stays and Shift-Command-L leaves. This check cannot detect every custom editor or protect against closing a tab or window.

### File uploads

When you use a website’s file control, check the site named by the Mac file picker. Select the files and choose Share, or press Escape to cancel. That site can read the files as soon as you confirm, even before submitting a form. It can also send their contents elsewhere. Only choose files you intend to give to that site.

Plume accepts regular files for the current HTTPS page. Folders, aliases, symbolic links and embedded frames are excluded. If one item fails validation, the whole selection is cancelled. The sheet closes if the page goes away or a competing question takes over. Return to the page and select again after navigation or a loss of focus.

### Ownership

Each ``MainWindow`` supplies a ``BrowserModel`` and a ``PageEngine`` for each live tab. The app supplies the space that owns the page’s website data. The window supplies native device controls below the address. See <doc:TabsFlow>, <doc:SpacesFlow> and <doc:SitePanelFlow>. The model starts with no web view. When SwiftUI asks ``PageView`` for a native view, ``WebKitPage`` creates one. Later requests borrow the same view.

When the browser asks about unsaved JavaScript blocks at quit, it hides the native page and removes it from keyboard and accessibility navigation. Cancelling reveals the same page. If the key window does not contain a mounted page, Plume uses a system alert instead. The in-window warning blocks new permissions and stops media capture. Existing location watches can continue until the final quit decision. Expiry or revocation can still close a page. Closing or sleeping a tab stops loading and removes the engine's reference to the view. Callbacks check which view sent them so a late result cannot replace a new page.

### Display

The sidebar button and Control-Command-S resize the current document throughout the slide. The page stays mounted and can reflow at each width. Hover leaves the viewport alone. The sidebar never requests an image of the page.

``BrowserView`` shows the window background or a temporary picture of the same tab during the first load and keeps the unfinished page out of hit testing and accessibility. A failed load removes the opening label. If WebKit refuses to start, the engine closes the navigation gate immediately and reports failure after SwiftUI finishes creating the view. Closing the page cancels that report. Termination ends the callback so a late completion cannot reveal a failed page. The article follows the system appearance and has no animation.

### Web content

For a clicked download link or PDF, the window supplies an ordinary download list. See <doc:DownloadsFlow>.

The offline article is a fixed HTML string with no external resources. It has a content security policy that permits inline styles only and prevents form submission and base URL changes. The delegate checks both navigation actions and responses through ``NavigationPolicy``. See <doc:Architecture> for the engine choice and <doc:Security> for its configuration.

### Recovery

``PageFailure`` maps network and process errors to short explanations in ``RecoveryPage``. A failure before commit can reveal the previous document again. Only an eligible HTTPS GET can be retried there. After a failed commit or loss of the web process, Try again opens the tab’s last committed destination in a new page. Plume never retries a crash automatically. A certificate warning has no retry or override.

If a failed document had location access, Plume releases it and keeps the original failure message and recovery options. The location-specific message appears only when ending access itself caused the page to close.

When a window becomes active, ``EngineVersion`` compares WebKit’s bundle version with the installed property list off the main actor. A difference suggests reopening Plume. Missing metadata leaves the window alone.

### Full-screen video

When full-screen video opens, it dismisses outstanding website and device questions so Escape exits the video. A new website panel ends the video presentation before taking keyboard input.

Start playback and click Full-screen video in the address bar. ``VideoPresentation`` checks up to 100 video elements in the main document on demand. Its isolated script temporarily enlarges the first playing video with a layout box. Embedded players in frames and complex page layouts can prevent expansion. The native strip keeps the site name and an exit button visible above the page.

Escape or the button restores the player. Unsubmitted address text stays in the tab’s memory while the bar is hidden. Closing the tab clears it. The window returns to its previous mode if Plume expanded it. Changing tabs or starting navigation ends the presentation.

### A website’s full-screen control

Use the page’s own control to expand a gallery, player or other element. WebKit checks for user interaction and moves the web view into a separate window. Once that window is active, ``WebKitPage`` places ``FullScreenNotice`` above the page. It shows the top page’s host and port, including when a player comes from an embedded site. Plume has no frame identity from this transition. The notice keeps the warning if WebKit lacks evidence of a secure connection.

Press Escape or click Exit full screen. The button closes WebKit’s media presentations, which can also close picture in picture. Changing tabs, starting navigation or losing the current document requests an exit. Plume also requests an exit if it cannot verify the page and window, if a file choice or page question is open, or if a device grant could lose its indicator. See <doc:SitePanelFlow>.
