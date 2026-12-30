# Extensions

Review optional extensions and their access: Safari extensions for WebKit tabs, Chrome Web Store extensions for Chromium tabs.

## Overview

Open Settings → Extensions, Window → Extensions or the puzzle piece beside Forward. They share one pane for the last ordinary space. When extensions are active, the puzzle piece opens their actions and the Extensions command. Plume lists the Safari web extensions of the apps directly inside Applications, with each app’s own name and icon. Nothing appears until such an app is installed. The list refreshes when the pane opens or its window becomes active again. Up to 32 extensions are shown.
Review access lists the app’s identifier, its developer team and the required permissions and sites before the first grant. Turn off stops the provider and forgets the grant.
An extension with different permissions needs a new review. Saved approvals are encrypted for one provider in one space. Earlier plaintext approvals require a fresh review. Optional permissions, native messages, arbitrary new tabs and private windows are unavailable. An extension that requires any other permission can’t start, and its card names what it needs.
Removing the app stops the extension and hides its card. The sealed approval stays, so an app update in progress doesn’t revoke access. Turn off, or clearing the space’s data, forgets the grant.

### Configure a provider

After allowing access, choose Settings beside Turn off, or open the provider’s action popup using the puzzle piece and use its own options control. A visible action popup can request the same settings tab for its own provider in its original window, using either the extension’s options API or its tab-creation API with the exact declared options address. A fragment can identify a section of that page. Other destinations and tab configurations are refused. The button appears when the loaded extension declares an options page. For example, choose a content blocker’s filter lists or configure SponsorBlock in its own interface. Settings opens a full-size tab in the last active ordinary window. Choose its sidebar row to return without losing your place. Done closes that tab. Each provider controls how it saves changes. Plume keeps extension data for the selected ordinary space. It does not import settings from a Safari profile.

``ExtensionOptions`` creates a dedicated view only on request, with WebKit’s configuration for the active context. The native heading and Done control remain outside its content. Navigation must resolve back to this context. The tab has no browser website address, history entry, preview or saved session record. A tab-creation request receives a reference only to its provider’s isolated options document. An existing settings tab is reused and the signed provider is revalidated. Private windows cannot host it. Disabling the provider, unloading it or clearing the space closes its settings tabs in every window.

### Trust and lifetime

Discovery reads property lists and the team claimed by each signature. It runs no extension code and grants nothing. When two apps claim the same identity, the one whose signature is valid is listed. Linked bundles, oversized property lists and identifiers with characters that could alter a signature rule are skipped. A name is only the app’s file name, so the review shows the identifier and team too.

``BrowserAddon`` checks the app and plug-in signatures, sealed resources, identity and developer off the main actor. The app must come from the Mac App Store or carry a Developer ID signature, and the approval is bound to its team and extension identifier. ``ExtensionHost`` compares the signed plug-in identity before and after parsing and again when a browser window becomes active. A failure or a reported context error stops the provider. If the system cannot unload it, quit Plume. The stable controller and storage identifiers belong to one space. The storage name also includes the developer’s team, so another app with a copied identifier starts empty. An extension from before Plume did that keeps its first name and its data. An extension’s background page, popup and settings share that space’s website data and proxy route. A change of route stops every extension of the space, and the next settled page starts it again. WebKit on macOS 26 stops the app if these pages use different stores, so settings stay closed when they don’t match. A fresh random extension address is independent of those identifiers.

### Page access

``ExtensionWindows`` reports live tabs and their observed address, title and loading changes. A popup needs an action on the visible document in the key window. Plume checks the provider and page belong to the same controller before dispatch, before popup presentation and before opening requested settings. The popup points into the visible document beside the sidebar, including in split view.
``StarterRules`` compiles one small third-party list before the first remote page. A compilation failure stops the request.
An empty start page leaves a new controller unopened. The first ordinary document or the Extensions pane can open it. A window that returns to the start page still checks an existing host on activation. Automatic extension startup waits for a ready web document and runs serially. A loaded extension can still be preparing its rules. No page report proves it has begun filtering.

### Provider updates

An installed provider app supplies the update. Check the signed provider, plug-in, resources, space, access and authenticated approval again. A new build with unchanged identity and rights can retain approval. Changed access, an invalid receipt or a changed provider requires review. A failed signature prevents activation.

### Chrome Web Store extensions

Open an extension’s page in the Chrome Web Store and choose Add to Plume in the sidebar. The store’s own button works only in Chrome. Plume downloads the package, checks its signatures and shows what the extension can do. Add Extension agrees to that access, restarts Chromium and reopens its pages. Settings → Extensions → Open Chrome Web Store leads to the store.

The puzzle piece beside Forward lists the extensions of a Chromium tab, with each one’s icon and badge. Choosing one opens its popup beside the page. Without a popup, the extension hears about the click. Its items also appear in the page’s menu. The first extension you keep in the sidebar gets its own button beside the puzzle piece. The sidebar has no room for more, and a site’s permission icon takes that place while it shows. Every extension stays in the puzzle menu. They show the icon and badge that the extension chose for the page. Each space keeps its own button, badge and menu items.

Settings → Extensions shows each extension’s access and opens its settings in a tab. It turns an extension off without deleting anything, and removes it with everything it saved. A switch moves only after the change is on disk. If Chromium can’t finish a removal, the extension stays off and in the list, and Plume tries again when Chromium next starts. If the store takes an extension down or calls it harmful, Plume turns it off, keeps what it saved and tells you once. You can turn on again one that was only taken down. A command can have keys that work while a Chromium page is in front. The developer’s suggestion counts unless Plume, a menu or another extension already uses those keys. Keys you chose come before a suggestion, and between two of the same kind the first extension in the list has them. The other one says that its keys are taken. ``ChromeShortcut`` keeps the browser’s own keys out of reach.

If Plume can’t read its list of extensions, none of them run. Start Over sets the file aside without deleting it. If a refusal by the store can’t be saved, the extension still stops at once, and the preferences keep it off until the list agrees. Plume runs up to 256 extensions at a time.

An extension works in every ordinary space, with separate data in each. It never runs in private windows, temporary Chromium pages or WebKit tabs.

### What works

Chromium runs the extension’s scripts, worker, storage, request rules and messages itself. Plume supplies the parts that Chrome’s own windows supply: tabs, windows, zoom, pictures of the visible page, the toolbar button, its popup, menu items, keys and the settings page. ``ChromeTabs`` answers those requests and delivers their events. An event starts a sleeping worker, so nothing keeps it running.

These functions of Chrome aren’t available: tab groups, the side panel, bookmarks and history of the browser, recording of tabs, moving, muting or pinning tabs, private windows, the size, place or state of a window, Chrome’s privacy settings, other apps on this Mac, managing other extensions, and control of proxies, site settings or debugging. An extension that requires one of the last three can’t be added. One that wants to reach other apps or extensions is added without that access, and its review says so. A password manager that needs its Mac app may then work only in part. A function that isn’t available answers with an error, so an extension never believes that something happened. A page the extension asks for in a window of its own opens as a tab. When it closes that window, only the tabs it opened that way close. A picture shows the window that the extension named, or none if the page or its access changed meanwhile. An extension that prepares its page scripts at launch can miss the page that starts Chromium. Reload that page once.

An extension may ask for optional access while it runs, such as one more site. Plume shows that question over the front window, only for access the developer declared and only within five seconds of your click or key in a page of that extension. An extension’s frame inside a website can’t ask. Allowing it restarts Chromium. Take Back Extra Access removes it again. Chromium’s profile remembers optional access and restores it while the manifest offers it, so the engine leaves optional lists out of the manifest that Chromium reads. `getManifest()` therefore doesn’t show them.

### Only verified files run

Chromium runs whatever files its engine names, and another program could change the engine’s folder. So Plume keeps its own list of the extensions you added, with a digest of the exact files it verified and your choice for each one.

- Plume sends this list each time the engine starts, before Chromium does. An extension that isn’t on the list, is turned off, or has a single changed, added or missing file isn’t loaded. Its card says that Chromium didn’t load it.
- ``ChromeExtension/prepare(_:id:key:script:chromium:)`` saves the finished manifest as `plume-manifest.json`. The engine writes Chromium’s own `manifest.json` from it at every start and leaves out what Plume never gives. Chromium keeps its rule indexes in `_metadata`. These two are the only parts outside ``ChromeExtension/digest(of:)``.
- An update is on the list before its files are in place, so a crash between the two leaves either version able to run. Each version carries its own access, without anything it no longer declares.
- The engine replaces the old files only at a start, and only with files on the list. It keeps the old ones until the new ones are in place, and puts them back if it was interrupted. A removal comes before anything added after it.
- An extension from before Plume kept digests is accepted once with the files it has, and checked from then on.

The check protects against files that changed while Chromium wasn’t running. A program that already runs with your account can still change a file in the moment after the check, as it can with any browser’s files.

### Chromium’s own profile

Chromium loads the listed extensions in every profile it opens, and it always opens one that belongs to no space. A second copy would run there without the space’s proxy, and removing the space wouldn’t erase its data. Left alone, Chromium also reopens the profile used last, which can be a space, before the engine has applied its rules to it. These steps prevent both.

- The engine starts Chromium with `--profile-directory`, so only that empty profile opens by itself. It then reads the choice back and refuses to start if Chromium opened another one.
- Before each start, the engine saves Chromium’s own `extensions.disabled` setting in that profile. If it can’t, no extension loads anywhere.
- After the start, the engine cancels every request from that profile. No page uses it.

Removing an extension also deletes what an earlier version of Plume let it save there.

### Files on this Mac

Chromium treats an extension from a folder as its developer’s own work, and lets it read files unless a profile says otherwise. Plume loads store extensions from folders, so two independent steps refuse that access.

- ``ChromeExtension/connecting(_:)`` writes a policy for the extension’s pages and worker that names their connections without `file:`. It holds from the first moment of the first run. File patterns also leave the site lists.
- The engine saves Chromium’s own refusal in every space’s profile, for each extension and for its folder.

### User scripts

Script managers such as Tampermonkey run scripts that you add and no store has checked. Such a script can read and change every site the extension reaches. Allow User Scripts is therefore off for each extension until you turn it on in Settings → Extensions and confirm the warning. Removing the extension forgets the choice.

Several independent steps keep it off. Each one fails closed.

- ``ChromeExtension`` takes the `userScripts` permission out of the manifest before the engine receives the files, wherever the developer wrote it. Chromium doesn’t offer the function to an extension without that permission.
- Plume’s list carries the person’s choice to every start, and the engine writes the manifest from it. A missing or damaged list loads no extension.
- The engine sets Chromium’s own Allow User Scripts preference to the same choice in every profile, which clears an older agreement.
- Only Plume’s signed connection to its engine carries the choice. ``ChromeTabs`` has no request that changes it, and an extension that asks for the permission is refused without a question.
- At every start the engine reports what it really loaded, and Settings shows it.

Turning it off restarts Chromium at once, which also stops scripts in pages that are already open.

### Updates

Plume asks the store for newer versions at most once a day, while a Chromium tab is open. A new version waits for the next start of Chromium, so pages never reload by themselves. A version that wants more access stays out until you choose Review Update on its card or its store page. The review names what is new. Cancel keeps the version you have. Reviewing downloads it again, and the daily check doesn’t. More access means a new permission with private reach, reading the page when you choose the extension, or a site that the old patterns don’t cover. An older version than the installed one is refused. After a failure Plume waits ten minutes, then twice as long each time, up to a day.

An extension works in every space, so downloads and checks follow the proxy rules of all of them. If one space blocks the store, or two spaces need different proxies, updates wait and Settings → Extensions says why.
