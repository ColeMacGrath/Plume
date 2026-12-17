# Site permissions

Plume asks before letting a website use your camera or microphone.

## Overview

The question appears below the address, outside web content. For an embedded site, read both the requesting address and the page that contains it. Escape denies the request. Shift-Command-A allows it. macOS can still refuse access.

### Decisions

Each space has its own ``SitePanelModel``. Answers last until quit or reset. A decision covers the top-level site, the requesting frame’s site, whether it is embedded, and the requested device. Nonstandard ports matter. A combined request needs both devices. A saved denial blocks a combined request too.

The saved list distinguishes the main page from embedded frames and shows each requester, device and answer. Active indicators and Reset stay visible during another question. Choose Reset site permissions to forget that page’s choices for all requesting frames and stop capture across windows in the space. Switching tabs stops capture in the tab you leave. The quit warning stops capture across the space and declines device requests, including saved grants, while it covers the controls. The camera and microphone labels reflect active capture reported by WebKit. Allowing access alone does not mean a device is on.

### Boundaries

``WebKitPage`` checks the committed HTTPS document, server trust, encrypted content, frame origin and active window. An unanswered request ends on navigation or when the tab disappears. Only one device question can be open in the space. A site must wait five seconds between new questions.

The app has no location entitlement. On macOS 27 the delegate explicitly denies location. Older systems lack this callback. The tests use simulated sites and devices. The Debug fixture starts its request after the permission view attaches to the selected page.

### Website JavaScript

On a secure website, choose Website JavaScript beside Reload or press Option-Command-J. Check the site name. Use Shift-Command-J to block or allow JavaScript for future loads of that site in this space. Save your work before reloading with Command-R. Open pages keep their existing setting until reloaded. Other windows in this space use the new rule on their next load. Device permissions are separate.

Ordinary sites can run JavaScript by default. The setting covers the main document and its embedded content. It is separate for each exact host and nonstandard port. The standard HTTPS port and its implicit form share one choice. A change belongs to the space even if you dismiss the controls. Navigation and normal quit wait for the save. If saving fails, JavaScript stays blocked for new loads. A new block that could not be saved lasts until quit. Choose Retry Save to save temporary blocks in this space. Up to 10,000 blocks can be saved. At the limit, allow scripts on a previously blocked site to make room. A retry gives priority to the site you chose. Other temporary blocks stay active even if they do not fit. Plume asks before quitting with temporary blocks. Press Escape in the window to keep them or choose Quit Without Saving to discard them. If all windows are closed, a system alert asks instead. Private sessions and the built-in article keep scripts off.

``ScriptPolicy`` reads stored restrictions before the first website navigation. If the read fails, scripts remain off. Plume checks the final main-frame response and cancels a redirect if its required permission differs from the one WebKit received. It never silently resubmits a form. Instant Back can bypass normal loading. Plume checks the current document for possible edits before resuming a suspended page. It declines the return if the destination’s rule has changed during this session or the site loaded while its settings were unavailable. Open the address directly to load it with the current rule.
