# Browser

A web tab starts with HTTPS and keeps the committed site visible during navigation.

## Overview

New tabs use the native <doc:StartPageFlow>. Command-N opens a separate window. Command-W closes the selected page. On the last empty start page it closes the window. Shift-Command-W closes the whole browser window.

An empty Start page creates no web view. When a document opens, WebKit creates its view first and starts the initial load in a separate task. Closing the page cancels that task. Website requests still wait for the required content rules.

### A temporary window for an assistant

Enable **Allow MCP assistants** in <doc:SettingsFlow> first. Start Plume’s executable with only `--mcp` from a local MCP client. ``AssistantApp`` opens one window. The native decision stays beside the document. **Allow once** applies only to the displayed request. Escape declines. Leaving the active window, cancelling, waiting a minute or replacing the document invalidates the pending approval. **End session**, closing the window or disconnecting releases the temporary browser. Restart the client to create a fresh session.

| Request | Limit |
|---|---|
| `open_page` | Give `url` as an absolute HTTPS URL up to 1,024 bytes. Check the cleaned destination. An acknowledgement means navigation was requested. Wait for loading to finish. |
| `current_site` | Share the verified authority alone. |
| `read_page`, `page_headings`, `page_links` | Review up to 6,000 UTF-16 units of main document text or up to 24 HTTPS links within that budget. Queries and fragments are stripped from returned links. |
| `find_text` | Supply `text` up to 256 bytes. Check the excerpt for a case-insensitive match. Only the result is shared. |
| `go_back`, `go_forward`, `reload_page` | Use only this window’s temporary navigation history. |
| `zoom_in`, `zoom_out`, `reset_zoom` | WebKit magnifies the rendered page without changing layout. Chromium uses its own page zoom. |
| `page_status` | Check loading, failure, engine, zoom and website JavaScript without reading a URL. Wait for a ready WebKit page before requesting scripts. |
| `inspect_dom` | Read a bounded WebKit outline of visible semantic text. |
| `scroll_page`, `reveal_text` | In WebKit supply `direction` as up, down, top or bottom, or `text` to scroll to the first matching prose anywhere on the page. The review says whether there is a match before the page moves. |
| `enable_site_scripts` | WebKit only. When JavaScript is off, request a reload with site scripts. **Allow this site** covers the exact HTTPS authority until a visit to another site, another grant, an engine switch, a pause or a disconnect. Reloading replaces the current document and history. Only the person reviewing the request can extend permission to the session. |
| `switch_engine` | Give `engine` as webkit or chromium. Reopen the verified URL without transferring history or cookies between engines. Chromium has no DOM tools and rejects redirects. |
| `create_space`, `change_space`, `edit_space` | Give the exact `space` name and, for rename, `newName`. Switching affects the confirming ordinary window only. |
| `add_link`, `add_link_rule` | Give `space` and a public HTTPS `url` for a bookmark in the active space, or `domain` for a new incoming link rule. |
| `add_proxy` | Provide `name` and `endpoint` with host and port. Saves an inactive endpoint without credentials. Saving changes the proxy policy and ends Release sessions. |

Manual review starts with JavaScript off. Approve a request for one WebKit site or select automatic browsing and review the preselected JavaScript option. Scripts can make network requests. Chromium assistant pages stay script-free. Pause invalidates pending results, revokes session access and closes the page without sending another request. Cookies and other website data of the session go with it. Unsaved edits can be lost.

To automate, select **Automatic browsing** on an open request and confirm the permissions named on the button. Leave the temporary window visible. The floating MCP control stays above the page in full screen. The pause button restores **Ask every time** and **Stop** ends the session. Website elements cannot take over the screen. Pages can try to mislead the assistant. Data may go to its provider without another preview. Keep private information out of this window.

For every ordinary change, switch to a regular window of the same build and confirm the details there within one minute. A client cannot inspect the ordinary window. Names are limited to 80 UTF-8 bytes. A missing, busy or stale window can refuse the request. Do not retry automatically. See <doc:Security>.

### Reading side by side

Drag a tab over the page. The wider guide marks the side it will occupy. Drop it to start a split with the other side empty. Drag a second tab over either side. The first page slides across as you cross the divider. Move back to reverse the preview. Drop to finish the pair. Reduce Motion makes the switch immediate. An ordinary click opens a tab or its existing group. You can leave a group unfinished while you work in another. A closed pinned site can be dragged the same way. Its page opens on that side, and the other side waits for the next tab or pin. Drag the address field over the page to place the current page the same way. Click a pin that already fills one side and its saved address opens again on the free side as an ordinary tab. The pin keeps its own page.

Tabs → Split view or Control-Command-2 starts a group with the current page on the left. Choose Add to split view from another tab’s menu to fill the free side. You can also drag one row onto the center of another in the sidebar, or one card onto another in all tabs. Use the icons beside each Split view heading to swap that group’s sides or ungroup its tabs. See <doc:TabsFlow>.

Rest the pointer on the middle of the divider for a moment and ``SplitMenu`` offers to hide the gap or leave split view. It never opens while a button is pressed, so dragging the divider stays undisturbed. Settings → General has the same choice. ``SplitGap`` keeps one setting for every version. Without the gap, ``SplitSeam`` hides the line that AppKit draws and the second page covers its place. The divider still drags.

``BrowserSplit`` uses the system divider. Drag it to give either page more room. ``SplitPaneLabel`` names each native pane when it joins the window. Moving the divider does not walk the view hierarchy. Each presentation borrows its live document inside a separate host so retiring an old pane cannot detach the new one. A checkmark and underline identify the active one. Click a side to activate it, or press Control-Command-1. The first click selects the page without interacting with its contents.

The address field, reading controls and security panel belong to the selected tab. The inactive page cannot answer prompts. The two visible pages stay awake. Leave split view to use website full screen. Closing one side returns to the other. Leaving the pair with Control-Command-2 keeps both tabs. Split layout lasts only in the current window.

### Navigation

Type a private IPv4 address to try HTTPS first. If the connection fails at the root address, **Review HTTP visit…** can open a separate warning. Cancel returns to the original error. Enter the HTTP scheme explicitly to request an isolated visit directly. Choose **Visit once** to keep the decision temporary or **Add HTTP Exception…** to confirm the exact host and port in an ordinary space. After you add an exception, typing the address opens the HTTP visit as soon as HTTPS fails. An exception never accepts a certificate. A router’s own path, such as `/#/login`, also gets the offer and opens at the device’s first page. Public sites that don’t support HTTPS stay closed.

The temporary page shows Not secure. On iPhone and iPad the address shows an open lock, and in the Mac style the same words as on the Mac. An address with a saved exception also shows a short notice once in each tab. Local services can use JavaScript, same-port WebSockets and same-origin redirects under the rules in <doc:Security>. Click a link or enter the full HTTP address of another port on the same private IP to open that service in this tab. Confirm the displayed port unless you already saved it. The new page can use the tab’s temporary cookies. Open a new tab for a separate session. Public HTTP pages remain restricted to a single request. Never enter passwords. Remove saved choices in Settings → Privacy or in Site information on a secure page.

The address and navigation controls live in the sidebar. The card shows the page’s title above its committed site. Back and Forward share the top row with extension actions in ordinary spaces. Stop and Reload use one fixed button at the right end of the address field. Share appears to its left while the sidebar is at least 248 points wide, and stays in the File menu. A narrower card gives that room to the host. The site icon opens site information. It can sit beside the document, hide or float above it. See <doc:TabsFlow>. The address can be edited, copied and replaced before the first document appears. ``BrowserModel`` offers the requested address as typed text, never as a verified site. Submitting another HTTPS address then starts the tab over, because an unseen page has nothing to lose. Back, Forward, Stop and site information wait for a document. Before the first commit, a neutral globe accompanies the requested host and explicit port in the field. This hint omits the path and query and grants no site actions. At commit the same field shows the actual host and its transport status, even while resources are loading. While typing, the verified identity stays separate from the draft. An insecure connection retains its warning. Navigation controls and read-only site information become available when the verified document appears. Changing site settings still waits for the load to end. Click the resting address or press Command-L to select the full committed web address for copying or editing. Click again to place the insertion point. An accent outline shows while the field has the keyboard. Leaving the field restores the host if nothing changed. A partial edit remains in the tab. Return submits it and Escape clears the draft. Only submission runs ``AddressInput``. It upgrades typed HTTP addresses to HTTPS and sends search words to Google as one query item. International dots in domain names count as address separators. A localhost address stays local even when a query or fragment follows the host directly. There are no suggestions or requests while typing.

Option-Command-Left and Option-Command-Right move through history. WebKit also handles two-finger swipes. Moving between sections of one document updates the address without starting a progress indicator. Only a provisional navigation starts tracking a new load. A completed HTTPS load can add an ordinary visit through the app. See <doc:LibraryFlow>. Command-R reloads. So does pulling the page down with two fingers from its top, about 140 points, and letting go. ``PagePull`` follows a trackpad or Magic Mouse in both engines and ``PullDrop`` shows how far it is. A plain wheel, a flick to the top, scrolling inside a box and a page that uses the scrolling itself never reload. Command-period stops a load without reporting a network failure on an open page. ``LoadProgress`` observes the fraction loaded, while ``LoadControl`` observes only whether a load is running.

``SiteIdentity`` shows the committed host and explicit port separately from the draft. Hover over the site to read the full address. During a provisional load the previous site remains visible. A rejected input or failed request shows a message without substituting the requested site for the current one.

When the sidebar is hidden, ordinary visits leave the page unobstructed. A native site label stays above a permission question, website message or new tab offer until the decision ends. It uses the committed address even when an edit is pending.

### Requests from a website

A recent trusted click in the focused HTTPS page can open one checked HTTPS link or JavaScript button destination in a child tab. The child receives no opener. A focused embedded HTTPS frame needs its own trusted click and current script permission for both sites. An embedded request without that evidence is dropped without prompting. Form bodies, sign-in windows and automatic window creation do not use this path. Sites that open a blank window and fill it later can still fail.

``PagePanels`` keeps one unconfirmed new tab offer at a time. Allow pop-ups in this tab enables Open tab for the requesting site in this live tab. Each opening needs a separate click. Turn it off from the address lock to withdraw that choice. The idle page has no persistent pop-up control. Command-click or use Open Link in New Tab for a background tab. The new page starts at the checked HTTPS destination with ordinary browser controls.

Website messages show the committed site separately from the plain text. The first 512 Unicode scalars fit in the card or scroll in a bounded reading area above the actions. Long authorities show their ending and reveal the full name on hover. The native question floats over the upper left of the selected document. A shield blocks page interaction and hides the document from accessibility during the decision and briefly after dismissal. A mounted web view conforms to ``ShieldedPage``. While shielded, it exposes no accessible children. Once released, AppKit supplies the current children and reading order. Other page views hide while shielded. The controls keep their final positions. Refusing works at once. A button that agrees waits until the question has been readable for half a second, in every appearance and in split view, so a page can’t place a question under a click or a key press meant for it. The wait starts again when the window becomes active. While the shield is up, Chromium pages get no pointer, keyboard, editing or menu events, a held button is released outside the page and the Mac’s arrow replaces the page’s own pointer. On dismissal only the empty measured shape returns to the top edge. No website pixels, reply or text are saved for the effect. The draft stays visible beneath the dimming layer. The 180 ms click shield outlasts the 100 ms backdrop fade. Shift-Command-O acknowledges a message or submits a reply. Escape declines a question. The browser declines additional messages during a question and for five seconds afterward. Ordinary HTTPS sites can run JavaScript subject to the space’s site rules. See <doc:SitePanelFlow>.

Before leaving a website outside a form submission, Plume checks whether WebKit reported an edit in the page or an embedded frame. Instant Back uses the same check. If you only typed in a search field on the main page, you can open results, follow suggestions or go back without a warning. This also works when the site uses JavaScript to open results. Typing a search never clears a draft elsewhere on the page. Plume relies on how the site identifies its fields, so a plain text box with no search information can still trigger a warning.

The warning adds a tinted backing behind the text so the page stays visible without obscuring the message. Escape keeps the draft and Shift-Command-L leaves. Plume cannot tell whether a site saved an edit automatically. A custom editor might never report a change. Closing a tab or window is outside this check. A foreground HTTPS page can advance after a trusted submit-button click or Return followed by a trusted submit event within the same native form when only credential fields in that form changed. These include password, email, username and one-time-code fields identified by their HTML type or autocomplete hint. An email address alone needs an explicit sign-in path. Google’s identifier and challenge pages also support their specific Next controls. The permission expires after three seconds and never reads the fields. Reload, Back and edits in embedded frames still use the regular check. Separate authentication sessions keep the stricter check for possible editors.

### Share, print and export

Share clean link uses the last committed HTTPS location with verified transport. Hover to see the link first. The query and fragment are omitted, so a shared view can differ from the original. Path segments can still contain sensitive information. Sharing is unavailable during editing or loading and on an insecure page.

Print and Save Full Page as PDF appear under File. Printing requires the printing entitlement. Direct PDF export also requires permission to write to the selected file. Plume checks the running signature and offers these commands for ready pages in ordinary windows. A PDF export uses the native save panel and checks the original window, page, address and document identity again. ``PagePrinting`` asks WebKit to paginate the whole document using print styles. AppKit runs the save on its printing thread. Plume keeps access to the selected file until the completion callback arrives. Some websites hide or rearrange content for print. Plume never builds a full-height bitmap.

In a Chromium tab, the engine writes the paginated document into Plume’s private temporary folder. ``PagePrinting`` checks that file. Plume then saves the bytes where the person chose, or hands them to PDFKit for the same print panel. The folder disappears afterwards.

A website’s own Print button opens the print panel too. The page may ask once by itself, as receipts and tickets do. One press opens one panel. After that it needs a click or key press in the last five seconds. A request made while the page loads waits for it to finish. In WebKit a hidden page never opens the panel, but its request waits until the page is visible. A new page counts as hidden for a few milliseconds while its window appears. ``PagePrintButton`` provides this for WebKit, and the engine’s renderer helper provides it for Chromium. A Print button inside an embedded frame does nothing, because Plume can print only the whole page.

### File uploads

When you use a website’s file control, check the site named by the Mac file picker. Select the files and choose Share, or press Escape to cancel. That site can read the files as soon as you confirm, even before submitting a form. It can also send their contents elsewhere. Only choose files you intend to give to that site.

Plume accepts regular files for the current HTTPS page. Folders, aliases, symbolic links and embedded frames are excluded. If one item fails validation, the whole selection is cancelled. The sheet closes if the page goes away or a competing question takes over. Return to the page and select again after navigation or a loss of focus.

You can also drop up to 64 files from Finder on a Chromium page. The pointer shows a copy badge only where the page accepts files. The page learns how many files you are holding, but not their names or contents, until you let go. Plume then gives it private copies under the same rules as the picker. A folder or app refuses the whole drop.

### Menus and spelling in Chromium pages

Right-click a Chromium page for a native menu. An ordinary spot offers Back, Forward, Reload and Print. Selected text offers Look Up and a search with the chosen provider, which opens a tab only when picked. Look Up belongs to macOS and may contact Apple, so private windows and spaces with proxy rules don’t offer it. macOS marks misspelled words as you type, and the menu offers up to five corrections. A picture in the main document offers Copy Image, also when it is embedded in the page or made by a script. A beep means the picture couldn’t be copied, and the clipboard keeps its contents. Learn Spelling adds a word to the Mac’s shared dictionary, so private windows don’t offer it. ``ChromiumMenu`` holds the engine’s bounded description of the click.

### Save and fill logins

Click the name or password field of a sign-in page. ``LoginSuggestions`` lists the logins saved for that exact site in this space. Pick one with the pointer, or with the arrow keys and Return once the list has been there for half a second. A passkey needs a click. Touch ID or the Mac’s password opens it. Escape or typing hides the list. Fields that don’t belong to an existing login show nothing.

After a sign-in works, ``SaveLogin`` offers to save it, or to update a password that changed. The page stays usable meanwhile. Never for This Site stops the offers there. If Plume can’t remember that, the offer comes back and says so. ``SavedLogins`` in Settings → Privacy searches, shows and removes logins, and turns the offers off.

Passwords… opens a native card. Click a field there and macOS offers the logins from Apple Passwords. Fill sends them to the page. The AutoFill menu of a right-click also works in both engines. Neither knows the site, so check the address first.

### Sign in at work

Some work sites accept the Mac’s work account or a certificate instead of a password. ``WorkQuestion`` names the site and what it would learn. Choose Cancel, Just Once or Always for This Site. With several certificates, pick one first. Private windows don’t offer Always. ``WorkSites`` in Settings → Privacy lists the sites that no longer ask and removes them. See <doc:Security> for the limits in each engine.

### Create and use passkeys

When a site offers a passkey, ``PasskeyQuestion`` names the site and account. Create Passkey asks for Touch ID or the Mac’s password and saves it in this space. To sign in, use the site’s passkey button and pick an account, or pick a passkey under the name field where the site supports that. Cancel or Escape tells the site only that the request ended. Settings → Privacy lists passkeys with the logins. Removing one asks first, because the site can’t give it back.

``PagePasskeys`` holds this state for one page. ``PageLogin`` holds the state of its logins. See <doc:Security> for how both are protected.

### VoiceOver and other assistive apps

WebKit describes its pages to assistive apps by itself. For Chromium, ``PageReader`` does this. It starts when an assistive app first looks inside a page, so nobody else pays for it. ``PageOutline`` holds the page’s parts, ``PageRole`` translates them into the Mac’s roles, and ``PageElement`` offers each one as a native element. VoiceOver’s rotor lists headings, links, regions, fields, pictures, tables and lists. Pressing an element scrolls it into view and clicks it, unless something else covers it. Alerts and live regions are announced while the page has the keyboard. When Chromium replaces a page, the reader forgets the old one and asks the new one to describe itself. Long descriptions are read away from the main actor, in order.

Some limits remain. The page tells assistive apps when its keyboard focus moves, but an app that asks for the focused element gets the page as a whole. Moving to a link or button scrolls to it without moving the page’s own keyboard focus. Text can’t be selected through an assistive app, and tables have no row or column numbers.

### Protected playback in Chromium

Services that sell video or music often ask the browser for copy protection, known as DRM. Chromium in Plume has none, so it refuses. ``ProtectedPlayback`` then offers to try the page in WebKit, which supports Apple’s FairPlay. It promises nothing, because the service decides whether to accept WebKit. Some sites ask only to identify the browser, so the card also says that nothing needs to change if nothing is failing.

- **Not Now** hides the offer for that site in this space until Plume quits.
- **Just Once** reopens the page in WebKit for this tab.
- **Always for This Site** also saves the rule listed in Settings → Privacy → Browser. It covers subdomains.

Plume never switches by itself. The card appears after the page loads, leaves the page usable and doesn’t take the keyboard. Calls, edits and downloads must finish first. Sign-ins stay with Chromium. ``PagePlayback`` holds this state for one page. The offer needs a refused request, so a player that fails for another reason, such as a missing H.264 decoder, shows nothing.

### Dragging in Chromium pages

Cards, rows and pictures can be dragged within one page. ``ChromiumView`` shows the item under the pointer. Letting go where the page doesn’t accept it, or pressing Escape, returns the item to its place. Reduce Motion skips the return. When the pointer leaves the page, macOS carries the item, so a picture, link or selected text can go to Finder, another app or another tab. A picture dropped in Finder is marked as a download. Files, pictures, links and text from elsewhere can be dropped where a page asks for them, but not on another website embedded in it.

### Ownership

Each ``MainWindow`` supplies a ``BrowserModel`` and a ``PageEngine`` for each live tab. The app supplies the space that owns the page’s website data. The window supplies native device controls below the address. See <doc:TabsFlow>, <doc:SpacesFlow> and <doc:SitePanelFlow>. The model starts with no web view. When SwiftUI asks ``PageView`` for a native view, ``WebKitPage`` creates one. Later requests borrow the same view.

When the browser asks about unsaved JavaScript blocks at quit, it hides the native page and removes it from keyboard and accessibility navigation. Cancelling reveals the same page. If the key window does not contain a mounted page, Plume uses a system alert instead. The in-window warning blocks new permissions and stops media capture. Existing location access can continue until the final quit decision. Closing or sleeping a tab stops loading and removes the engine's reference to the view. Callbacks check which view sent them so a late result cannot replace a new page.

### Display

The sidebar button and Command-S resize the current document throughout the slide. The page stays mounted and can reflow at each width. Hover leaves the viewport alone. The sidebar never requests an image of the page.

``BrowserView`` shows ``LoadingPage`` or a temporary picture of the same tab until the first verified HTTPS document can accept input or the load finishes. Stop remains available while that document waits for resources. History recording still waits for completion. ``LoadProgress`` follows WebKit’s estimate along the top edge of the document with either sidebar position. The line overlays the page without changing its size or accepting clicks. VoiceOver gets a native progress value. Increase Contrast uses one ink color. Reduce Motion removes interpolation between estimates. A failed load removes the line. An initial cancellation allows a quarter second for a replacement navigation to start. Plume never resends the cancelled request. If WebKit refuses to start, the engine closes the navigation gate immediately and reports failure after SwiftUI finishes creating the view. Closing the page cancels that report. Termination ends the callback so a late completion cannot reveal a failed page. The article follows the system appearance and has no animation.

Plume allows a quarter second from receipt of a cancelled first Chromium request for a replacement to start. If none starts, Plume offers recovery without sending another request. A late completion cannot reveal the closed document.

Chromium shows a short progress line while its process starts. Finishing the internal blank page cannot clear that line. Plume reveals the first HTTPS document when it has both a frame and transport evidence for the exact committed address. Images and other resources can keep loading. Chromium rechecks transport at load completion, including mixed content. A call can continue through a same-document address change only while Chromium confirms its grant.

### Web content

For a clicked download link or PDF, the window supplies an ordinary download list. See <doc:DownloadsFlow>.

The offline article used for document tests is a fixed HTML string with no external resources. It has a content security policy that permits inline styles only and prevents form submission and base URL changes. The delegate checks both navigation actions and responses through ``NavigationPolicy``. See <doc:Architecture> for the engine choice and <doc:Security> for its configuration.

### Find and zoom

On iPhone and iPad, More → Find waits for the card to close. If the tab has changed, a question is waiting or the original document is gone, the search stays closed. On iPad, Page → Find on page (Command-F) uses the same system navigator. See <doc:TouchInterface>.

On Mac, Command-F opens ``FindBar`` above the document. Its ``SearchField`` keeps one editable accessibility element throughout a search. Automatic spelling corrections and punctuation substitutions stay off. Opening the field focuses it without sending an empty search to WebKit. Return and Command-G move forward. Shift-Command-G moves back. Matches wrap and ignore case. ``FindModel`` waits 140 ms after typing, keeps just the newest pending change and limits queries to 2,048 UTF-8 bytes. Plume sends the phrase only to the native document search. Escape, navigation and leaving the tab dismiss it. A page can observe some effects of a search, including scrolling and selection changes.

Command-plus, Command-= and Command-minus change layout zoom from 50% to 300%. Command-0 resets page zoom and magnification. Pinching keeps the document under the pointer. WebKit receives the original magnify events. Chromium scales its shared frame locally, moves the magnified viewport before passing excess scroll to the document and maps clicks back through the same transform. Pinching never changes the saved layout zoom. ``SiteZoom`` remembers explicit changes for an HTTPS host and port. The next document for the same site and space picks up the new value at commit. Encrypt up to 1,024 saved entries under a space-specific purpose. Debug and temporary views use memory only. Removing a space clears its zoom table.

### Shortcuts a page can use

``BrowserKeys`` keeps the shortcuts that open, close and identify pages: tabs, windows, the address, Back, Forward, Reload, Stop while loading, site information and Settings. A page never receives them. It sees every other Command shortcut first, in both engines, so a meeting site can mute with Command-D and an editor can use its own Find, zoom and print. Plume runs its own command only if the page leaves the keys alone, and only once.

WebKit does this itself. For Chromium, ``ChromiumView`` numbers the key press and the engine returns the number if the page did nothing with it. Plume then acts only if the answer comes within two seconds and the same page still has the keyboard. Extension shortcuts come before the page.

### Moving to another website

The address names a new site as soon as Chromium commits it, while its first picture can take longer. ``ChromiumView`` keeps the old picture for at most 250 ms and then shows an empty page, so one site’s picture never stays under another site’s name. Extensions and tab previews get no picture until the new site has drawn. While Plume restarts Chromium, the last picture stays, faded, because it doesn’t answer clicks or keys. The new page then hears whether it has the keyboard.

### Recovery

A Google Safe Browsing full-hash match stops the Chromium main document and displays a native warning with attribution. When a lookup is unavailable, browsing continues with a brief notice and sidebar status. The setting also applies to private windows. See <doc:Security> for the data shared and coverage limits.

``PageFailure`` maps network, proxy kill-switch, and process errors to short explanations in ``RecoveryPage``. When a forced proxy is unreachable, Try again keeps the original engine and the checked HTTPS GET, even on the first visit from the start page. The active tab can resume an unsent request when the proxy returns. A manual block, a changed rule, a rejected tunnel or a request with a body requires a separate decision. There is no direct bypass. A failure before commit can reveal the previous document again. Only an eligible HTTPS GET can be retried there. After a failed commit, Try again opens the tab’s last committed destination in a new page. A certificate warning has no retry or override. Return to the previous page if it is still available. Otherwise Open new tab starts fresh when there is space for another tab. The action that is safe comes first and has Plume’s color: Try again for a lost connection, or leaving the page for a rejected certificate, a dangerous site or a missing page. Only the browser can choose a recovery state.

A website’s own 404 page always stays. When the main document answers 404 over HTTPS and states a length of zero, ``PageFailure/missingSite(_:)`` names the start page of that server, and Plume explains what happened instead of showing a blank page. The previous document stays, and the page offers to go back or to open that start page as a new request. WebKit refuses the empty answer before it commits. Chromium replaces it with an error of its own, so the engine service adds the HTTP status to that message, but only when the status belongs to the address that failed and not to the page behind it. An answer without a stated length still shows as an empty page in WebKit. Frames, previews, sign-in windows and assistant sessions never get this page.

A public site asked for over HTTP is only tried over HTTPS. If its server refuses that connection or never answers, ``PageNavigation/missingHTTPS`` makes the page say so. ``WebAddress/askedForHTTP`` remembers how the address was asked for. It changes only the words and never offers or permits an HTTP visit. An unknown name, a certificate problem and an address on the person’s own network keep their usual pages.

### A page that stops

A page’s process can end for lack of memory, because of a mistake in the engine or because hardware memory tagging caught one. WebKit reports all of them the same way, so Plume names no cause and never blames the site. Only that tab is affected. ``PageStop`` keeps what the tab needs to go on: the address, whether this already was a second try, and whether hardened browsing can be added. It lives in memory, belongs to one page and is never logged or saved.

- **First stop.** ``RecoveryPage`` offers Close tab and Retry with hardened browsing. ``PageStop/hardening(_:in:)`` offers that only for a verified HTTPS page that isn’t hardened yet, on a system that supports it and without Lockdown Mode. The choice goes into the ``ProtectionPolicy`` of the same space or private window before the page opens, so WebKit applies it to the first request, and Site settings shows it. If it can’t take effect, the page stays stopped. Every other page gets a plain Retry.
- **Second stop.** Plume suggests no other try, only Close tab or Open new tab. Going to another page, or using Back, Forward or Reload, starts over.
- **A new request.** ``BrowserModel/reopen(_:)`` always asks for the address with a plain GET in the same tab, space and engine. A form is never sent again, a local file never reopens and a download never repeats. A Chromium page also offers Open in WebKit, which explains that sign-ins stay with Chromium.
- **iPhone and iPad.** iOS ends hidden pages to get memory back, which is ordinary. Such a page loads again by itself when the person returns to it, once within 20 seconds and only if it came from a plain GET. ``PageStop/mayRepeat(_:type:)`` decides that. A page that stops in front of the person explains itself instead. WebKit often reports a loss only when the app is back, so the first three seconds on screen still count as hidden.
- **Pictures.** ``IsolatedImage`` tries each picture once per request. If the helper ends, answers with invalid pixels or takes longer than four seconds, the placeholder stays.

### Default pages

``ScenePage`` lays out every page that Plume shows in place of a website: a drawing, a heading, and the words and buttons it is given. ``SceneMessage`` is its small version for an empty list. To add one, add a case to ``VaneScene`` that returns its drawing as values, then pass it to either view. See <doc:Look> for when Vane, the feather in those drawings, may appear.

- **Data.** ``SketchMark`` is one shape with its paint. A ``SketchLayer`` groups marks that move together with an optional ``SketchEntrance`` and the answer to the main button. Drawings hold no text that needs translation and are hidden from assistive apps.
- **Drawing.** ``SketchMarks`` paints each layer once in a `Canvas`. After that only its transform and opacity change, so an entrance never repaints a shape. There is no timer and nothing moves after the entrance except a blink, the eyes that follow the pointer and the answer to the main button.
- **Room.** ``SceneLayout`` gives the words their full height first. The drawing shrinks and then leaves before anything scrolls. Controls stack when they can’t share a row.
- **Reduce Motion.** The finished drawing appears at once and stays still.

Offline, unreachable and missing pages also offer the game in <doc:GameFlow>, below their own buttons and quieter than all of them.

If a page with location access fails, Plume ends the access and shows the usual recovery.

When a window becomes active, ``EngineVersion`` compares WebKit’s bundle version with the installed property list off the main actor. A difference suggests reopening Plume. Missing metadata leaves the window alone.

### Full-screen video

When full-screen video opens, it dismisses outstanding website and device questions so Escape exits the video. A new website panel ends the video presentation before taking keyboard input.

Use the player’s own control or start playback and choose Full-screen video from the Page menu. ``VideoPresentation`` checks up to 100 video elements in the main document on demand. Its isolated script temporarily enlarges the first playing video with a layout box. Embedded players in frames and complex page layouts can prevent expansion. The native strip keeps the site name and an exit button visible above the page.

Escape or the button restores the player. Unsubmitted address text stays in the tab’s memory while the bar is hidden. Closing the tab clears it. The window returns to its previous mode if Plume expanded it. Changing tabs or starting navigation ends the presentation.

### A website’s full-screen control

Use the page’s own control to expand a gallery, player or other element. WebKit checks for user interaction and moves the web view into a separate window. Once that window is active, ``WebKitPage`` places ``FullScreenNotice`` above the page. It shows the top page’s host and port, including when a player comes from an embedded site. Plume has no frame identity from this transition. The notice keeps the warning if WebKit lacks evidence of a secure connection.

The notice uses regular Liquid Glass with a solid high-contrast fallback. It fades after four seconds unless the pointer or keyboard focus is on it or VoiceOver is active. Move the pointer to the top center to reveal it again.

Press Escape or click Exit full screen. The button asks the controller of the current full-screen window to cancel. If the controller is unavailable, you click again, or the same presentation remains in full screen one second later, Plume closes WebKit’s media presentations. This fallback can also close picture in picture. Changing tabs, starting navigation or losing the current document requests an exit. Plume also requests an exit if it cannot verify the page and window, if a file choice or page question is open, or if a device grant could lose its indicator. See <doc:SitePanelFlow>.

Chromium pages use the same notice, rules and exits. Chromium checks for a click and draws into Plume’s view, so ``ChromiumFullScreen`` lends that view to its own black window over the page and expands it with the macOS transition. Escape goes to this window before the page. Returning restores the view, its size and the keyboard focus. Closing the tab during the transition releases the window without taking the page back. If Plume refuses, Chromium tells the page at once.

### Sites that need a name and password

Some routers, archives and work sites ask for a name and password before sending a page. ``WebsiteQuestion`` names the exact host and port and starts in the name field. Return signs in and Escape shows the site’s own refusal. A wrong answer asks again, up to five times for one visit. Both engines ask only for the HTTPS server being opened in the visible tab. Pictures, frames, other servers, previews, assistant pages and system sign-in windows never open this question. The engine keeps the answer in memory for the session. Plume never saves or logs it.

### Unsent work in Chromium

A Chromium page can ask to confirm before you leave it, but only after you have used it. Plume shows its own leave warning and never the site’s wording. Stay keeps the page, its address and your work. If the tab is hidden or its window isn’t active, the page closes without asking. WebKit pages use Plume’s own check for edits instead.

### Links from other apps

On the Mac only Release declares HTTP and HTTPS as supported schemes, in both versions of the app, so a build under test never offers itself for your links. On iPhone and iPad Debug declares them too, because the simulator is where the default browser choice is tried. The ordinary window group receives them, never a private window. ``ExternalLinks`` validates the original link before converting standard HTTP to HTTPS. Invalid addresses cannot turn into searches. Up to sixteen links wait in memory during restoration or a decision. Explicit link rules take priority. Other links open in a full tab in the receiving ordinary space, with its cookies, script rules and history. An empty start tab can receive the first link. A failed open never repeats over plain HTTP. See <doc:PeekFlow>.

An external app’s incoming HTTPS code authorization request can name one custom callback and a state. If a visible, committed HTTPS page from the original authority requests the same callback with one code and the matching state, Plume checks for one Developer ID-signed application directly in Applications registered for that endpoint. A server redirect during a provisional navigation cannot establish that authority, so Plume cancels it. The supported endpoints have an explicit host and a recognized authorization callback path. Single-slash custom redirects stay outside this return mechanism. Returns to a local port have [their own](#Apps-that-wait-on-a-local-port). The native question names the verified site and application. Open app confirms this single return and Cancel leaves the page open. The system handoff path for a continued webpage, ordinary browser navigation and separate system sign-in windows never use this offer. It expires after ten minutes, ends on a browser navigation command and cannot be restored or reused.

### Apps that wait on a local port

Developer tools such as Xcode often end a sign-in at a port of this Mac, for example `http://localhost:54545/callback`. No engine in Plume opens plain HTTP there, so the page would wait forever. ``LoopbackReturn`` recognizes such a request from the app’s original link, in both engines and in the system sign-in window. When the site returns with the same port, path and state, Plume cancels the navigation and asks. A sign-in through another account provider often returns with a server redirect while its page still loads. That cancelled load isn’t a failed page, so the question stays. ``WebsiteQuestion`` names the site where the sign-in started and the exact local address. Cancel is focused and nothing is sent before **Continue**.

Plume then sends that one address to the waiting app over the loopback interface, without cookies or page data. ``SignInReturnPage`` says whether the app answered, the person refused or the space’s proxy settings stopped it. An ordinary tab opens the secure page that the app names next, if any. The offer works once, ends after ten minutes and also ends when the tab closes. A link inside a page never starts one, only a link from another app does.

### Opening other apps

A page can link to another app through its own URL scheme, for example a Return to app button after signing in to a desktop app. ``AppLink`` accepts only a bounded link without credentials. Web, file, script, network share, terminal and automation schemes stay excluded, along with Apple's private `x-apple` schemes. ``AppHandler`` asks macOS for the default app, rejects Plume itself and accepts only a code signature from Apple, the App Store or a Developer ID. The app must be in an Applications folder or part of macOS, and name the scheme itself. One in Downloads or on a disk image can’t answer. The check covers the sealed resources and nested code before the question and again after it. Gatekeeper still validates the whole app when it opens.

A committed main-frame document is identified by its verified site. A redirect during a clicked navigation, such as an Authorize button, is attributed to the HTTPS server that issued it. WebKit reports the click behind a redirect only from macOS 27 and iOS 27 on, so macOS 26 refuses these. The navigation is cancelled at once and the current page stays visible. The native question names the site, the app, its identifier and its signing team. Cancel is focused and Return does nothing, so a page cannot rush the answer. After Open, Plume checks the document and the handler again and opens the exact link with that exact app. Nothing about the link is logged, saved to history or passed as arguments. Only one question shows at a time. After an answer, a page must wait five seconds before asking again, unless your own fresh click in that page, or a clicked navigation that redirects, makes the request. Plume checks the click in an isolated script, so a page cannot fake one by activating a link itself. A request without a click during that pause is not dropped silently. A quiet notice, like a blocked pop-up, says the request was paused. Review… asks the full question, and Dismiss forgets it. A newer request replaces the notice, and navigation clears it. Embedded frames, previews, assistant sessions and system sign-in windows cannot ask. Chromium tabs still decline app links.

### System sign-in

System sign-in windows and incoming app authorizations with a verified return use WebKit for the callback checks, even if the space normally opens Chromium. This preserves the space’s proxy rules and leaves its engine preferences unchanged. Ordinary links and Handoff use the selected engine.

``BrowserAuthentication`` accepts one request with an HTTPS start and system callback matcher. It declines extra headers and overlapping requests. Only the associated main frame can return a matching URL to Authentication Services. No callback opens through another app's scheme handler. A return to a local port asks in the same window, as described above. Some waiting apps then close the window themselves. Otherwise Plume shows the result without the last website’s address and closes the window two seconds after a delivery. With VoiceOver on, it waits for Close. A refusal or a failed return stays open. Closing the native window cancels the request. When the app withdraws it, Plume closes the window and still reports the end, because the system holds back every later sign-in until then. Only an ordinary session shares the default space's cookies and script rules. Ephemeral sign-in uses a fresh memory store and temporary JavaScript policy. Sign-in documents never receive download or upload services.

### Secure connection failures

A rejected connection may report an invalid date, a certificate that is not valid yet, an unknown issuer, an untrusted server, a client certificate problem or an encrypted transport failure. Plume uses the system error code and offers no certificate bypass. The previous document, if any, remains distinct from the failed destination.

### Compact playback

Page → Float video window keeps the verified site in a native header. The original document remains in the browser. See <doc:FloatingVideoFlow>.

### Reopen a page in the other engine

The first Chromium tab or an explicit change to Chromium in Settings starts a separate service. Selecting Chromium without opening a page prepares just the service for 12 seconds. Opening Plume alone starts no service. The service loads the signed framework and then verifies the installed extensions before Chromium starts. The service stays warm for 30 seconds after its last tab closes. Switching back to WebKit asks an unused service to quit after a second, allowing at least ten seconds from launch to avoid rapid restarts. A live page in any space keeps its engine. Plume releases replaced document views and leaves WebKit process reuse to macOS. A tab opened during shutdown waits for the old service to release its profiles. Plume then checks the current script and proxy rules before sending the new request. A closed tab cannot send a waiting request. Unexpected disconnection ends live pages without replaying their requests.

If you change a space’s default during a load, the selected tab keeps loading. After it finishes, press Command-R or click Reload to use the new engine for the verified HTTPS address. Plume checks the window, space, selected tab, site rule and document again before switching. A call, pending approval, edit or transfer can prevent the switch. Normal reloads keep the tab’s engine. Closing the tab or choosing another navigation discards the pending change.

Choose Page → Open in Chromium or Open in WebKit, or press Option-Command-E. Save edits first. Plume makes a new request for the committed HTTPS address. It does not transfer sign-ins, history, form contents or permission prompts between engines. The tab keeps its override through sleep. A Chromium tab with script state, typed input, a transfer or capture stays awake. Assistive apps can read pages in both engines.

### Check for updates

Choose **Plume → About Plume** to see the running version and build. A release in Applications checks automatically. ``UpdatePanel`` shows the signed build, download percentage and verification. Close About to keep browsing. An update that is ready stays ready while Plume looks for a newer one, and the newer one replaces it only after it passes the same checks. If the file is gone, Plume downloads it again. About says that Plume is current only after a fresh answer. When the update is ready, the sidebar shows **Update ready** in every space, or its symbol with icons only. It opens About and never quits by itself. Choose **Update and Restart…** to review the restart. Cancel keeps Plume open. Confirming still goes through the usual quit checks, including unfinished downloads. After a successful replacement the installer opens the new copy. Quitting normally later installs without reopening. Closing the last window alone does not install an update.

If a previous installation did not finish, check that Plume.app is in Applications and that you can replace it. A quick relaunch can interrupt replacement. The installer keeps the earlier app until the new one passes its checks, and puts it back if they fail. The next update moves that copy to the Trash.

About also says when this Mac lacks a macOS security release that the publisher knows of. WebKit’s own fixes arrive that way. A button opens Software Update.
 Local builds, custom proxy policies and unavailable networks show explanations in About. See <doc:Security> for verification and replay protection.
