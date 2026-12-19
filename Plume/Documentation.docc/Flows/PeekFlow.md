# Peek and incoming links

Read a link in temporary storage before choosing to open a tab.

## Overview

Shift-click a top-level HTTPS link in a verified page. A card grows from the pointer. Escape, the close button or a click on the surrounding shade returns to the source. Leave split view first. A native decision takes priority.

### What the header means

The header starts with the requested host. After navigation commits, it follows the actual authority. A warning icon means the site’s identity is unverified. Open in tab is available only for a completed secure destination in the shipping build. This makes a fresh request in the originating window, including when that window is private. It never copies form data or a login from the preview.

### Links from other apps

Incoming links first pass through <doc:LinkRulesFlow>. Unmatched web links open in an ordinary tab using the receiving space’s website data. The temporary mini window remains an offline Debug preview. Shift-click still opens the isolated card.

### Privacy

``PeekModel`` owns a fresh, nonpersistent store. The preview uses the source’s script restrictions without its stored cookies, extension host, history recorder or device services. A site can still receive a network request and observe the connection. Plume restricts top-level preview navigation to HTTPS GET requests and closes the engine on dismissal. There is no automatic transfer of an account or password. See <doc:BrowserFlow> and <doc:Security>.
