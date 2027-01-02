# Site permissions

Plume asks before letting a website use your camera, microphone or location.

## Overview

### Playback and pop-ups

Open the lock for a secure page. Site information uses the system glass popover with a solid surface when Reduce Transparency or increased contrast requires it. Plume requests a playback gesture by default and explicitly denies autoplay on each unapproved navigation where WebKit supports the checked switch. A direct play action still works. Allow autoplay applies to the exact HTTPS site and port in this space, including media in its page. Reload to grant an exception. Turning it off revokes the exception on future loads and asks WebKit to apply the gesture requirement in already open pages in this space, including pages that switch content without reloading. A playing video may finish, and pressing Play still works. If the live switch is unavailable, save your work and reload when ready. Plume never reloads a page on its own to apply this change. The site still decides when to start playback. Private choices last only in that window. Allow pop-ups in this tab lets the site offer an Open action. Opening an unverified destination still requires confirmation. Both controls live in site information. Device questions and active indicators stay visible. Forget site clears the local playback exception and this tab’s pop-up choice.

The safe response comes first. Device and location questions prefer keyboard focus on the denial button. Escape denies the request. For a leave warning, Escape stays on the page. When several resources are active the indicators and reset action can wrap onto separate lines. Each device symbol has a spoken name. The popover and questions include the text alongside the symbols.

The site icon at the address opens the panel. Option-Command-J also works with the sidebar hidden. The script panel groups status and any save warning beside the actions inside the scrolling popover. This keeps the current page state separate from the next-load setting even in a narrow window.

The native question floats over the requesting page. Device indicators keep the spoken names in a compact badge. The expanded controls show the active devices in text and emphasize the exact requesting hosts. It starts beside a visible sidebar or below the committed site when the sidebar is hidden. The glass buttons start on the left. The surface grows before input is enabled. The choice disappears immediately on dismissal, leaving only the returning glass. VoiceOver and reduced effects skip the travel. For location, Deny sits beside an Allow menu. Opening it grants nothing. Choose a duration explicitly. Escape in the open menu dismisses the choices first. Plume hides the page from accessibility while a request is open and during its dismissal shield. It shows the entire requesting host on a solid surface. Break opportunities are display-only. The label is nonselectable and its spoken form uses the exact host. For an embedded site, read both the requesting address and the page that contains it. Outside the menu, Escape denies the request. Shift-Command-A selects the shortest grant for location or allows the requested device. The Page menu shows Allow Location Once only during a location request in the active window. macOS can still refuse access.

### Local HTML files

Open **File permissions** to review the current file’s access to JavaScript, the internet and related files separately. A folder chosen in the system picker still needs approval before the file can read its contents. Turning on both internet access and related files shows a warning about sending private files.

Both Mac versions use a sheet and can remember access in an ordinary space. On iPhone and iPad the same choices open in the address card and apply once. Cancel discards changes. Leaving the document ends its review, so a late answer cannot apply to another review. See <doc:Security#Page-and-file-boundaries>.

### Decisions

Each space has its own ``SitePanelModel``. Camera and microphone answers last until quit or reset. A decision covers the top-level site, the requesting frame’s site, whether it is embedded, and the requested device. Nonstandard ports matter. A combined request needs both devices. A saved denial blocks a combined request too.

A hand in the toolbar indicates remembered choices. Open the lock or hand to review them. The saved list distinguishes the main page from embedded frames and shows each requester, device and answer. Active indicators replace the sidebar control. With the sidebar hidden, icons and Reset stay over the page. A competing device question keeps the indicators and Reset beside it. Choose Reset site permissions to forget that page’s choices for all requesting frames and stop capture across windows in the space. An approved main-page call can continue across tabs in the same window and space. Embedded WebKit device access ends when the tab is hidden and cannot be combined with a background call on that page. The quit warning stops capture across the space and declines device requests, including saved grants, while it covers the controls. The camera and microphone labels reflect active capture reported by WebKit. Allowing access alone does not mean a device is on.

### Boundaries

Each ``SitePanelModel/Prompt`` has a fresh identity for its lifetime on screen. An old Allow or Deny action cannot answer a new prompt, even if the same site requests the same device in the same tab. Saved answers use the site and device key separately.

``WebKitPage`` checks the committed HTTPS document, server trust, encrypted content, frame origin and active window. An unanswered request ends on navigation or when the tab disappears. Only one device question can be open in the space. Each site waits five seconds between prompts for the same capability, including requests from other frames. Camera, microphone, screen and location have independent limits. Resetting a saved microphone or camera choice lets that site ask again immediately for the device you reset. Reset itself never starts capture. A camera refusal cannot suppress a separate microphone request. A combined request still needs both permissions.

After site approval, Plume requests only the relevant device access from the system and rechecks the foreground document before answering. A system denial shows where to restore access: in Privacy & Security on the Mac, and with a button to Plume’s page in the Settings app on iPhone and iPad. ``PageWarning`` has the words for every platform and ``BrowsingNotice`` shows them for ten seconds. The notice returns when the site asks again. Once a person closes it, it stays closed until another document opens, so a website can’t keep it on screen. A refusal in the system’s own question is explained too, as soon as that question is gone. Retry the call after changing the setting. System consent cannot override a site denial.

A website message, leave warning, pop-up offer, full-screen video or website full-screen transition cancels an unanswered device question. Plume declines device requests while these controls are visible. Neither action saves a denial or ends a one-time location grant. Plume leaves website full screen if the page holds a camera, microphone or location grant.

The tests use simulated sites and devices. The Debug fixture starts its request after the permission view attaches to the selected page.

### Location

The Allow menu exposes each duration as a separate named accessibility action. Opening the menu cannot grant access. The decision still has to match the active page and question.

Only a trusted HTTPS main page running website scripts in an ordinary space can ask. Plume denies embedded frames. Both engines work on every supported macOS. A page that asks before you can see it waits, and its question appears when you open the tab. macOS controls Location Services separately. “Location allowed” shows the page’s permission in Plume. It does not indicate that macOS supplied a position. The first time you allow a site, macOS asks whether Plume may use your location. If macOS blocks it, a notice says where to change that. While a site has access, its location icon stands before Back, so the other buttons stay in place.

- **Deny** blocks requests from this site in this space until reset or quit. It ends one-time access for this site in other tabs. Those pages stay open.
- **Allow This Time Only** covers the current document, including repeated requests. Switching tabs leaves that document open.
- **Allow for a Day** lasts up to 24 hours, including time asleep. Plume checks both the saved end date and time elapsed since granting or loading the choice. Moving the clock back cannot extend a running grant. When the clock changes, the page and Privacy pane show the earlier deadline on the adjusted clock. After a restart only the saved dates are available, so this depends on the Mac’s clock. A date before the original grant invalidates it.
- **Allow Forever** lasts until reset. In Debug even remembered choices end at quit.

Choose Reset site permissions to forget this site's choices. Reset, expiry or loss of trust stops the position at once in both engines. The page stays open and learns that it lost access. A bank may need the location only to sign in, and ending it must not end the session. A site can still remember a position it already received. While the quit warning is visible, Plume refuses new requests. Existing location access can continue until quit is confirmed.

Before revisiting a site, choose Settings → Privacy or Window → Location Access. Check the ordinary space name before making a change. This pane also lets you add and remove HTTP exceptions by exact host and port. For location access, use the separate lookup field. Enter its exact name and port or paste an HTTPS address. Press Return or click Check to look it up locally. Choose Remove location access to cancel a day or permanent grant without changing other devices. Use the page controls for a one-time grant. After loading saved settings, Plume shows the location duration under the address even before the page asks. Only a document that has received a grant shows the separate Location allowed indicator.

``LocalLocationStore`` reads a bounded file on the first request, reset or inspection. Ordinary Release remembers up to 1,024 grants per space. A single task waits for the earliest deadline, including restored sites that have not been visited again. The encrypted record contains dates, durations, a profile identifier and a digest for each site. AES-256-GCM authenticates the file against this installation and space. An older plaintext list authorizes nothing. A new choice is required. A legacy file can remain readable until replaced on the next save. Plume never stores coordinates. Plume’s exported backups omit grants. Quit waits for grant reads and saves, including an expiry during a history write. If storage fails, new grants stop. Retry before quitting, especially after a reset. An earlier choice on disk could otherwise return at launch.

### Motion and orientation

On iPhone and iPad a website can ask how the device moves, as maps do for the compass. The question names the website and Plume remembers the answer in this space until it closes. A map often asks for motion and location at once. The second question then waits for the first answer, and leaving the page refuses both. Macs have no such sensor.

### Website JavaScript

On a secure website, click the lock or press Option-Command-J. The control beside Reload also opens the panel. Its symbol changes when the page has saved decisions or current device access. Check the site name. Use Shift-Command-J to block or allow JavaScript for future loads of that site in this space. Save your work before reloading with Command-R. You can reload with this panel open. A pending permission question or quit warning still blocks Reload. Open pages keep their existing setting until reloaded. Other windows in this space use the new rule on their next load. Device permissions are separate.

Ordinary sites can run JavaScript by default. Embedded HTTPS frames need permission from both the current page and the frame’s own site. An embedded redirect to a blocked site can leave that frame empty. An allowed frame does not enable scripts for its parent. It is separate for each exact host and nonstandard port. The standard HTTPS port and its implicit form share one choice. A change belongs to the space even if you dismiss the controls. Navigation and normal quit wait for the save. If saving fails, JavaScript stays blocked for new loads. A new block that could not be saved lasts until quit. Choose Retry Save to save temporary blocks in this space. Up to 10,000 blocks can be saved. At the limit, allow scripts on a previously blocked site to make room. A retry gives priority to the site you chose. Other temporary blocks stay active even if they do not fit. Plume asks before quitting with temporary blocks. Press Escape in the window to keep them or choose Quit Without Saving to discard them. If the key window has no mounted browser, such as when Location Access is in front or all windows are closed, a system alert asks instead. Private windows also allow JavaScript on validated HTTPS pages. A change in one applies only within that window. The built-in article and missing policies keep scripts off.

``ScriptPolicy`` reads stored restrictions before the first website navigation. If the read fails, scripts remain off. Plume checks the final main-frame response and cancels a redirect if its required permission differs from the one WebKit received. It never silently resubmits a form. Instant Back can bypass normal loading. Plume checks the current document for possible edits before resuming a suspended page. It declines the return if the destination’s rule has changed during this session or the site loaded while its settings were unavailable. After a new block, a tab that allowed scripted frames also declines Instant Back because the suspended frame list is unavailable. Open the address directly to load it with the current rule. A change to the ordinary tracking default also invalidates earlier suspended documents. Newly loaded history items can use Instant Back again after their current policy has been verified.

### Privacy and security

The site popover uses a solid surface to keep the origin and device controls readable over any page. It grows to 720 points, then scrolls. The proxy shortcut opens Settings → Privacy → Proxy. Use Browser for Chromium storage or Safe Browsing, and Sites for exceptions, location, local files and autoplay.

Open the lock and expand Privacy and security for tracking protection, fingerprint protection, hardened browsing, HTTP exceptions, link cleaning and website data. The group starts collapsed each time. A warning remains visible if protections are off. Opening the group checks storage for the current site. Collapsing it cancels an unanswered request to clear data. Site identity, active permissions, playback, pop-ups, JavaScript and appearance remain outside the group.

### Link privacy and site storage

The controls display the current trusted authority. On macOS 27, cleaning can be paused for outgoing links from that exact site until this store closes. Global Privacy Control stays on. The built-in block list remains active in every space.

“Clear WebKit site data” shows the group WebKit selected. The removal covers its cookies and storage, renews extension addresses before reuse and leaves extension settings in place. “Clear WebKit space data” also removes extension access and the controller's extension storage. Plume checks both stores and reports an incomplete result. Tabs can create new data immediately. Neither action removes saved files or the history list. Private controls are limited to that window.

### Extra tracking protection

Open the lock beside the address and expand Privacy and security. For ordinary HTTPS browsing, Extra tracking protection starts off unless enabled in Settings → General. Private windows, previews, isolated or insecure pages and system sign-in use the protected default. A pending verified app return also keeps this protection on and disables tab previews. It asks WebKit to limit tracker access to form fields, cookies and site storage. If a form treats a completed field as empty, turn this switch off and reload before entering anything again. Reloading can discard edits.

This leaves WebKit’s own protections in place. The choice covers all pages on that HTTPS host and port for this session in the current space or private window. A per-site change stays in effect until you change it again, clear the space’s website data or end the session. The ordinary setting applies to sites without a session choice. It does not sync. Turn it back on and reload to restore Plume’s extra protection. Fingerprint protection is a separate switch.

### Fingerprint protection

Plume asks WebKit to limit cross-site fingerprinting by default. An unavailable control shows a warning. A session choice affects future loads from that exact authority and cannot remove a protection the system already provided. Reload to apply changes.

### Hardened browsing

In Privacy and security, the Hardened browsing switch shows the choice for the loaded website. Change it and reload to override the default for this exact HTTPS host and port in this space or private session. Changing tracking or fingerprint protection alone never fixes the hardening choice in place. Forgetting a site or clearing its store removes the override.

Both Mac builds from macOS 26.4, iPhone and iPad use WebKit’s separate process with interpreted JavaScript. Demanding pages can be slower. System Lockdown Mode takes precedence. Chromium pages do not use this WebKit mode. See <doc:SettingsFlow> for the three defaults.

### Connection and site details

``SiteProxyControls`` inside the address lock popover shows the live proxy decision for the committed site (direct, local intercept, proxied with kill switch armed, or blocked) and lets an ordinary space apply a one-click per-site proxy override or open Proxy settings. It judges the page’s full address, so a rule for a path shows too. ``ProxyReloadQuestion`` asks here before a choice reloads open pages. See <doc:SettingsFlow> and <doc:Security>.

In an ordinary space, expand HTTP exceptions on a secure page to remove a remembered host and port. Clearing the whole space also removes these exceptions. See <doc:Security>.

Open the lock in the address bar or press Option-Command-J. While a verified page is loading, the panel opens with connection details expanded. The native popover stays attached to the address, including when the sidebar appears temporarily. The native glass rim and arrow surround a single solid area for the site and controls. This keeps changing page colors away from permission labels. Reduce Transparency or increased contrast restores a solid surface. Click outside or press Escape to dismiss. Plume checks the Mac’s current camera and microphone restrictions when the ordinary popover opens without asking for new access. The site is the committed HTTPS authority. Expand Encrypted connection to inspect the leaf certificate subject and expiration when macOS provides an evaluated chain. A certificate subject is supplied by the certificate and cannot rename the site. The control never initiates a new trust evaluation. Open the lock as soon as the committed page has verified transport, even if it is still loading resources. The site name and available connection details can be inspected while loading. The settings, permission changes, data removal and zoom controls become available once loading ends. A new provisional navigation closes the popover and requires fresh evidence before reopening.

Save files without asking lets this exact HTTPS site and port save ordinary files that it starts by itself. Apps, installers and scripts still ask. The same choice is in the question about a file. See <doc:DownloadsFlow>.

Zoom updates the live page. Reset site permissions revokes the site's device decisions. Forget site clears the displayed WebKit data group, visits, device and location choices, zoom, page color, link cleaning, autoplay, saving files without asking, lowered tracking protection, HTTP exceptions and the saved work sign-in for that site. On a Chromium page it also clears the site’s cookies and storage there. Other hosts in the data group may be signed out. Open tabs, bookmarks, saved files, saved logins and blocked JavaScript stay. A failure may leave a partially cleared site.

### Open in the app of a website

On the Mac, the panel offers **Open in** with the name of an installed app when that app belongs to the website on screen, such as a video call service. macOS decides this: the website and the app name each other, and macOS checks both. ``SystemUniversalLinks`` asks once, when the panel opens. Pages load without any extra work, and Plume keeps no list.

The button opens the exact address, including its query, in that app. The page stays in its tab. ``SiteAppModel`` offers nothing on a page without a trusted connection or while a page loads. It finds the app again just before opening and stops if the page or the app changed. Plume never opens an app by itself. Private windows offer the button too, and using it tells the app which page was open.

Apple has to approve this ability first. Until then a Release build doesn't contain it. See <doc:AppStore>.

### Page colors

On macOS 27.3 and later, Adapt pages in Dark Mode follows the Mac's appearance. It is off until chosen, here or in Settings → Privacy, because WebKit does more work on light pages while it is on. See <doc:Performance>. Include this site lets a page keep its original colors. The first choice applies to the whole current space or private window. Each live view keeps its own preferences. A change updates those preferences without reloading, injecting scripts or disturbing a form.

Ordinary Release encrypts the color exception table for the space, like zoom. A private window retains nothing after closing. Forget site removes its color exception. If the WebKit switch fails its runtime check, the controls disappear.

### Calls in WebKit

An approved camera or microphone request from the main page starts a call in that tab. The tab stays awake while waiting for macOS, while capture is muted and until the final device track stops. When a site stops one device while an approved one still starts, the call waits up to five seconds for it. Hang up on its row or close the tab to end access. Resetting a device permission stops camera and microphone access.

Several tabs can hold calls together. WebKit mutes every other page in the app when one starts to capture. Before Plume grants a request, ``WebKitPage`` notes which devices of the other calls are live and turns only those on again, once. It stops watching soon after the new call is live, and after two seconds at most. A device that the site or the person had already muted stays muted. WebKit mutes the microphone and camera of a page together, so one that goes quiet alone during that moment was muted on purpose and stays muted. In a call with only a microphone, a mute at that exact moment looks the same as WebKit’s own, so check the row’s symbol after joining a second call. A mute made inside the page is never touched. WebKit gives no such notice for screen sharing, so sharing from one call can pause another. Its row then shows a crossed-out symbol, and **Turn microphone on** or **Turn camera on** in the row’s menu resumes it.

WebKit presents its own display chooser separately. Plume does not intercept that choice. A screen-only presentation may have no sidebar call control. Stop it in the meeting or in macOS. A missing camera or microphone indicator does not mean screen sharing has ended.

### Change the default engine

Changing the space default can reopen the selected HTTPS page of the window that opened Settings. Other tabs keep their engine. A site rule, including one for a parent domain, takes precedence. Plume rechecks the selection and document after checking for edits. Loading pages, private windows, sign-in callbacks, active device access and pending questions stay where they are. Save work first. Sign-ins and forms do not move between engines.

A Chromium page that asks for protected playback can offer the same change for one tab or as a site rule. See <doc:BrowserFlow>.

### Chromium permissions

In an ordinary window, the main HTTPS document can ask for a camera, microphone or screen. macOS may also ask for permission or deny access. Each screen request requires a fresh **Share once** decision. Check the site and hide private windows and notifications first. Embedded Chromium uses the full desktop source. There is no tab or window picker and system audio is excluded. Microphone access is a separate choice.

Plume does not offer Chromium’s embedded microphone and camera buttons. Meeting sites can use the standard media request before you join. The site may show different controls or go straight to Plume’s question. A site that only supports the embedded buttons needs a fallback.

Chromium may ask for the camera and microphone separately while the page is loading other resources. Plume holds one additional device request, including a microphone-only retry after a combined request. If macOS already blocks the camera, the combined request ends without saving a microphone decision. A background frame loading leaves the question open. A new main navigation or hiding the page cancels both requests. A site that only changes its own address, as meeting sites do before you join, keeps its question. Another site or a page without a verified connection ends it. If macOS asks first, Plume waits up to three seconds for its window to become active again and then checks the page once more. After approval the visible page can regain focus to select an input.

Any number of tabs in an ordinary window can capture, including several at the same site. A site can request additional streams in its tab, and can stop one device while the next one starts without ending the call. After an approved microphone or camera request, the document can observe that permission even when Chromium has no saved choice. This lasts until the document ends or a later request for that device is refused, because meeting sites stop a first test stream before the call uses the device. In temporary spaces, Chromium reflects the live microphone status at that site until the last matching capture ends, then restores its previous status. Camera access stays separate.

Switching tabs keeps capture available. The tab’s row shows which devices the site has permission to use. These symbols cannot tell whether the site is running a meeting, dictation or a device test. When Command-S hides the sidebar, the symbols and hang-up buttons move over the page. Stop presenting in the meeting to keep talking, or hang up to end all of that tab’s access. Chromium combines camera and screen video, so a symbol can remain until the last media track ends.

Following a link that replaces the document ends its streams and opens the destination normally, even on the same site. The new page needs its own permission request. Changing a fragment or history state inside the same secure document can keep the session active.

The native upload picker accepts regular files only on an unambiguous ordinary page. In Chromium, a file request doesn’t say which frame made it. If every frame shares the page’s verified origin or is blank, the picker opens at once. With another website embedded, it opens only when nobody has clicked or typed in that website for six seconds. See <doc:Security>.

### Consent and clearing

Device approval has a short delay to avoid accepting a prompt with the click that opened it. Denial remains available. Keep location choices for one use, 24 hours or until revoked. A missing or mismatched local receipt requires fresh permission. Use the native stop control to end capture.

Clear Chromium site data removes the storage of the open page’s exact origin and every cookie that page can read. Related sites that share a sign-in are signed out. Other subdomains keep their own storage, and cached files stay. The separate full reset in Privacy → Browser affects saved Chromium data for that space. Keep pending status until the engine confirms deletion. See <doc:SpacesFlow>.
