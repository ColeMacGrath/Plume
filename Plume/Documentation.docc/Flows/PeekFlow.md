# Peek and incoming links

Read a link in temporary storage before choosing to open a tab.

## Overview

Shift-click a top-level HTTPS link in a verified page. A card grows from the pointer. Escape, the close button or a click on the surrounding shade returns to the source. Leave split view first. A native decision takes priority.

### What the header means

The header starts with the requested host. After navigation commits, it follows the actual authority. A warning icon means the site’s identity is unverified. Open in tab is available only for a completed secure destination in the shipping build. This makes a fresh request in the originating window, including when that window is private. It never copies form data or a login from the preview.

### Links from other apps

Incoming links first pass through <doc:LinkRulesFlow>. ``MiniLinks`` holds up to sixteen checked incoming addresses. Only the first opens a document. The mini window offers Open in space to start an ordinary tab in the chosen space. The close button in the page header discards one entry. Closing the window discards the entire queue. Closing the source window removes its requests. There are no addresses in scene identifiers.

### Privacy

``PeekModel`` owns a fresh, nonpersistent store. The preview uses the source’s script restrictions without its stored cookies, extension host, history recorder or device services. A site can still receive a network request and observe the connection. Plume restricts top-level preview navigation to HTTPS GET requests and closes the engine on dismissal. There is no automatic transfer of an account or password. See <doc:BrowserFlow> and <doc:Security>.
