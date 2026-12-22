# Extensions

Review optional Safari extensions and their access separately in each ordinary space.

## Overview

Open Settings → Extensions, Window → Extensions or the puzzle piece beside Forward. They share one pane for the last ordinary space. When extensions are active, the puzzle piece opens their actions and the Extensions command. Plume recognizes uBlock Origin Lite and SponsorBlock in Applications.
Review access lists the required permissions and sites before the first grant. Turn off stops the provider and forgets the grant.
An extension with different permissions needs a new review. Saved approvals are encrypted for one provider in one space. Earlier plaintext approvals require a fresh review. Optional permissions, native messages, arbitrary new tabs and private windows are unavailable.

### Configure a provider

After allowing access, choose Settings beside Turn off, or open the provider’s action popup using the puzzle piece and use its own options control. A visible action popup can request the same settings tab for its own provider in its original window, using either the extension’s options API or its tab-creation API with the exact declared options address. A fragment can identify a section of that page. Other destinations and tab configurations are refused. The button appears when the loaded extension declares an options page. Choose uBlock Origin Lite’s filter lists or configure SponsorBlock in its own interface. Settings opens a full-size tab in the last active ordinary window. Choose its sidebar row to return without losing your place. Done closes that tab. Each provider controls how it saves changes. Plume keeps extension data for the selected ordinary space. It does not import settings from a Safari profile.

``ExtensionOptions`` creates a dedicated view only on request, with WebKit’s configuration for the active context. The native heading and Done control remain outside its content. Navigation must resolve back to this context. The tab has no browser website address, history entry, preview or saved session record. A tab-creation request receives a reference only to its provider’s isolated options document. An existing settings tab is reused and the signed provider is revalidated. Private windows cannot host it. Disabling the provider, unloading it or clearing the space closes its settings tabs in every window.

### Trust and lifetime

``BrowserAddon`` checks the app and plug-in signatures, sealed resources, identity and developer off the main actor. ``ExtensionHost`` compares the signed plug-in identity before and after parsing and again when a browser window becomes active. A failure or a reported context error stops the provider. If the system cannot unload it, quit Plume. The stable controller and storage identifiers belong to one space. An extension’s background page, popup and settings share that space’s website data and proxy route. WebKit on macOS 26 stops the app if these pages use different stores, so settings stay closed when they don’t match. A fresh random extension address is independent of those identifiers.

### Page access

``ExtensionWindows`` reports live tabs and their observed address, title and loading changes. A popup needs an action on the visible document in the key window. Plume checks the provider and page belong to the same controller before dispatch, before popup presentation and before opening requested settings. The popup points into the visible document beside the sidebar, including in split view.
``StarterRules`` compiles one small third-party list before the first remote page. A compilation failure stops the request.
An empty start page leaves a new controller unopened. The first ordinary document or the Extensions pane can open it. A window that returns to the start page still checks an existing host on activation. Automatic extension startup waits for a ready web document and runs serially. A loaded extension can still be preparing its rules. No page report proves it has begun filtering.

## Provider updates

An installed provider app supplies the update. Check the signed provider, plug-in, resources, space, access and authenticated approval again. A new build with unchanged identity and rights can retain approval. Changed access, an invalid receipt or a changed provider requires review. A failed signature prevents activation. Bundled Chromium extensions have a separate pinned installation path.
