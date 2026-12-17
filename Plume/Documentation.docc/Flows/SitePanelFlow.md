# Site permissions

Plume asks before letting a website use your camera or microphone.

## Overview

The question appears below the address, outside web content. For an embedded site, read both the requesting address and the page that contains it. Escape denies the request. Shift-Command-A allows it. macOS can still refuse access.

### Decisions

Each space has its own ``SitePanelModel``. Answers last until quit or reset. A decision covers the top-level site, the requesting frame’s site, whether it is embedded, and the requested device. Nonstandard ports matter. A combined request needs both devices. A saved denial blocks a combined request too.

The saved list distinguishes the main page from embedded frames and shows each requester, device and answer. Active indicators and Reset stay visible during another question. Choose Reset site permissions to forget that page’s choices for all requesting frames and stop capture across windows in the space. Switching tabs stops capture in the tab you leave. The camera and microphone labels reflect active capture reported by WebKit. Allowing access alone does not mean a device is on.

### Boundaries

``WebKitPage`` checks the committed HTTPS document, server trust, encrypted content, frame origin and active window. An unanswered request ends on navigation or when the tab disappears. Only one device question can be open in the space. A site must wait five seconds between new questions.

The app has no location entitlement. On macOS 27 the delegate explicitly denies location. Older systems lack this callback. The tests use simulated sites and devices. The Debug fixture starts its request after the permission view attaches to the selected page. Website scripts are currently disabled, so real calls still need a separate check once scripts are available.
