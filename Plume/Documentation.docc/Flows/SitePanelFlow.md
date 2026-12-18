# Site permissions

Plume asks before letting a website use your camera, microphone or location.

## Overview

The script panel gives its status and any save warning the full card width above the actions. This keeps the current page state separate from the next-load setting even in a narrow window.

The native question floats over the requesting page. It starts beside a visible sidebar or below the committed site when the sidebar is hidden. The glass buttons start on the left. Location options stack vertically. Plume hides the page from accessibility while a request is open and during its dismissal shield. It shows the entire requesting host on a solid surface. For an embedded site, read both the requesting address and the page that contains it. Escape denies the request. Shift-Command-A allows it. macOS can still refuse access.

### Decisions

Each space has its own ``SitePanelModel``. Media answers last until quit or reset. A decision covers the top-level site, the requesting frame’s site, whether it is embedded, and the requested device. Nonstandard ports matter. A combined request needs both devices. A saved denial blocks a combined request too.

The saved list distinguishes the main page from embedded frames and shows each requester, device and answer. Active indicators and Reset stay visible during another question. Choose Reset site permissions to forget that page’s choices for all requesting frames and stop capture across windows in the space. Switching tabs stops capture in the tab you leave. The quit warning stops capture across the space and declines device requests, including saved grants, while it covers the controls. The camera and microphone labels reflect active capture reported by WebKit. Allowing access alone does not mean a device is on.

### Boundaries

Each ``SitePanelModel/Prompt`` has a fresh identity for its lifetime on screen. An old Allow or Deny action cannot answer a new prompt, even if the same site requests the same device in the same tab. Saved answers use the site and device key separately.

``WebKitPage`` checks the committed HTTPS document, server trust, encrypted content, frame origin and active window. An unanswered request ends on navigation or when the tab disappears. Only one device question can be open in the space. A site must wait five seconds between new questions.

A website message, leave warning, pop-up offer, full-screen video or website full-screen transition cancels an unanswered device question. Plume declines device requests while these controls are visible. Neither action saves a denial or closes a document with a one-time location grant. Plume asks WebKit to leave website full screen if the page holds a camera, microphone or location grant.

The tests use simulated sites and devices. The Debug fixture starts its request after the permission view attaches to the selected page.

### Location

On macOS 27 or later, only a trusted HTTPS main page running website scripts in an ordinary space can ask. Plume denies embedded frames. The older WebKit delegate always denies access. macOS controls Location Services separately. “Location allowed” shows the page’s permission in Plume. It does not indicate that macOS supplied a position.

- **Deny** blocks requests from this site in this space until reset or quit. It closes other documents using a one-time grant for this site.
- **Allow This Time Only** covers the current document, including repeated requests. Switching tabs leaves that document open.
- **Allow for a Day** lasts up to 24 hours, including time asleep. Plume checks both the saved end date and time elapsed since granting or loading the choice. Moving the clock back cannot extend a running grant. When the clock changes, the page and Location Access window show the earlier deadline on the adjusted clock. After a restart only the saved dates are available, so this depends on the Mac’s clock. A date before the original grant invalidates it.
- **Allow Forever** lasts until reset. In Debug even remembered choices end at quit.

Choose Reset site permissions to forget this site's choices. WebKit has no public control for stopping an existing location watch. Reset, expiry or loss of trust closes affected documents in the space. Save edits first. Try again reopens the last destination without restoring a form. While the quit warning is visible, Plume refuses new requests. Existing location access can continue until quit is confirmed so that cancelling preserves edits.

Before revisiting a site, choose Window → Location Access. Enter its exact name and port or paste an HTTPS address. Press Return or click Check to look it up locally. Choose Remove location access to cancel a day or permanent grant without changing other devices. Use the page controls for a one-time grant. After loading saved settings, Plume shows the location duration under the address even before the page asks. Only a document that has received a grant shows the separate Location allowed indicator.

``LocalLocationStore`` reads a bounded file on the first request, reset or inspection. Ordinary Release remembers up to 1,024 grants per space. A single task waits for the earliest deadline, including restored sites that have not been visited again. The file contains dates, durations, a profile identifier and a digest for each site. A person with the file could guess a site and check for a match. Plume never stores coordinates. Plume’s exported backups omit grants. Quit waits for grant reads and saves, including an expiry during a history write. If storage fails, new grants stop. Retry before quitting, especially after a reset. An earlier choice on disk could otherwise return at launch.

### Website JavaScript

On a secure website, choose Website JavaScript beside Reload or press Option-Command-J. Check the site name. Use Shift-Command-J to block or allow JavaScript for future loads of that site in this space. Save your work before reloading with Command-R. Open pages keep their existing setting until reloaded. Other windows in this space use the new rule on their next load. Device permissions are separate.

Ordinary sites can run JavaScript by default. The setting covers the main document and its embedded content. It is separate for each exact host and nonstandard port. The standard HTTPS port and its implicit form share one choice. A change belongs to the space even if you dismiss the controls. Navigation and normal quit wait for the save. If saving fails, JavaScript stays blocked for new loads. A new block that could not be saved lasts until quit. Choose Retry Save to save temporary blocks in this space. Up to 10,000 blocks can be saved. At the limit, allow scripts on a previously blocked site to make room. A retry gives priority to the site you chose. Other temporary blocks stay active even if they do not fit. Plume asks before quitting with temporary blocks. Press Escape in the window to keep them or choose Quit Without Saving to discard them. If the key window has no mounted browser, such as when Location Access is in front or all windows are closed, a system alert asks instead. Private sessions and the built-in article keep scripts off.

``ScriptPolicy`` reads stored restrictions before the first website navigation. If the read fails, scripts remain off. Plume checks the final main-frame response and cancels a redirect if its required permission differs from the one WebKit received. It never silently resubmits a form. Instant Back can bypass normal loading. Plume checks the current document for possible edits before resuming a suspended page. It declines the return if the destination’s rule has changed during this session or the site loaded while its settings were unavailable. Open the address directly to load it with the current rule.
