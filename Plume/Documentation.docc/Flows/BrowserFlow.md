# Browser

A window displays one local article and releases its page when the window closes.

## Overview

The article works offline in light and dark. Command-N opens a separate copy. Command-W closes the current window.

### Ownership

Each ``MainWindow`` creates a ``BrowserModel`` and gives it a ``PageEngine``. The model starts with no web view. When SwiftUI asks ``PageView`` for a native view, ``WebKitPage`` creates one. Later requests borrow the same view. Closing the window stops loading and removes the engine's reference to the view. Callbacks check which view sent them so a late result cannot replace a new page.

### Display

``BrowserView`` shows the window background during loading and keeps the unfinished page out of hit testing and accessibility. A failed load or lost web process reveals a native message explaining how to try again with Command-N. If WebKit refuses to start, the engine closes the navigation gate immediately and reports failure after SwiftUI finishes creating the view. Closing the page cancels that report. Termination ends the callback so a late completion cannot reveal a failed page. The article follows the system appearance and has no animation.

### Web content

The document is a fixed HTML string with no external resources. It has a content security policy that permits inline styles only and prevents form submission and base URL changes. The navigation delegate admits only the first main-frame load at `about:blank`. See <doc:Architecture> for the engine choice and <doc:Security> for its configuration.
