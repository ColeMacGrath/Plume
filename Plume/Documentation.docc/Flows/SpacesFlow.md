# Spaces

Each space keeps its website data separate.

## Overview

A confirmed <doc:BrowserFlow> request can create, rename or select an ordinary space by exact name. The temporary assistant keeps its own website data.

Optional <doc:SyncFlow> shares display metadata. Local website identities and permission grants stay on each Mac.

Use Settings → Spaces to edit the directory. Switch spaces from the sidebar. Both use the same directory and deletion checks.

Saved HTTP exceptions are scoped to one device and space. A rename or script rule change keeps the current list. Backups never authorize a cleartext visit. Earlier plaintext profiles predate exceptions. Migration stops if one claims to have an exception. See <doc:Security>.

The app gives each window a ``SpacesModel``. Its pages share cookies, caches and site storage. Ordinary windows start in the initial space. Choose a dot at the bottom of the sidebar, swipe sideways over the sidebar with two fingers, or use Manage Spaces to switch to another one. The sidebar on iPad has all three. Each private window has its own temporary space.

### Opening a page

On first launch, ``BrowserLaunch`` waits for the restore record before creating any ordinary sessions. This keeps recovery work out of the task that starts the event loop. ``WindowSessions`` keeps the initial Release profile identifier in app preferences. A missing, malformed or zero identifier starts a fresh profile. ``WebKitStorage`` opens only the requested store when creating a web view. The configuration selects the store before the view exists. A website cannot supply a profile identifier.

Ordinary Debug browsing uses temporary stores per space. Each ``PrivateSession`` has a separate in-memory session and no tab store. Keep tab state, pictures and interaction history inside the originating space. See <doc:TabsFlow>.

Windows of the same ordinary space share its hardened browsing choice. Each private window uses the private default and has its own temporary website exceptions. See <doc:SettingsFlow>.

### Local metadata

The first ordinary database access registers the existing profile in SwiftData. ``SpaceDetails`` stores a name, order, tint, optional icon and exact authorities for script restrictions, local autoplay choices and sites that save files without asking. A returning profile retains its rules. Windows in the same ordinary space share a single in-memory script policy. Release persists both in the encrypted space metadata. Autoplay and download grants stay out of exported backups. Debug forgets them at quit. The offline restore command assigns fresh WebKit identifiers and remaps library references. See <doc:LibraryFlow>.

### Switching spaces

Use Control-Command-M to create, rename, reorder or select a space. Choose one of ten accents or use Custom color for the system color picker. Space icon offers one emoji or a selection of general-purpose system symbols. Automatic restores the original initial and dot. These choices are also in the space editor on iPhone and iPad. Save applies them together. The private mask never changes.

The editor keeps opaque sRGB components in ``SpaceTint`` and accepts only known names or six hex digits after a hash. ``SpaceIcon`` checks the same bounded selection for the editor, backups and sync. It never loads files or arbitrary symbol names. Old records without an icon keep their original appearance.

The bottom of the sidebar shows the nearby spaces in display order. A filled dot marks the active space, and each button announces its name on focus and shows it in a tooltip. In a large directory use the adjacent arrows or Manage Spaces to reach every profile. With the pointer over the sidebar, swipe horizontally with two fingers. Control-Option-Command with Left or Right cycles in display order. The start page and sidebar fit the name on one line. Long names shrink first and then end with an ellipsis. The full name remains available to accessibility tools. Reveal the sidebar to check the space during compact browsing. Click the space’s name, or its initial with icons only, and ``SpaceChooser`` lists every space in a popover. Manage spaces at its end opens Settings → Spaces. Color alone never identifies a profile.

``SpaceDirectory`` opens secondary registries on demand. Each window retains its separate tab lists, and all windows of a space share its pins. See <doc:TabsFlow#Several-windows>. Selecting a different space dismisses the old page’s prompts and revokes its live grants. Returning uses the existing model. A registry saves only its own window IDs. Closing a window removes its other tabs and leaves each space’s eligible HTTPS pins. The last window saves them closed. Quitting preserves recoverable lists.

### Removing a profile

Close the space’s tabs and release every view before calling ``SpacesModel/remove()``. A live view blocks deletion. Once clearing starts, even a previously created engine cannot reopen the store. Plume clears all website data types, releases the store and asks WebKit to remove its identifier. WebKit can briefly keep the store in use. Plume retries three times, then reports failure so the caller can retry. Keep the space marked for removal until deletion succeeds.

The directory retains the initial profile and refuses to delete a visible space or one with unfinished downloads. After WebKit removal, a single local save deletes the registered tabs, library blocks and space metadata. Plume then removes the space’s logins, passkeys, saved permissions, work sign-in choices, link rules that point to it and their receipts in the Keychain. Already downloaded files remain. A failed removal may be partial. Retry before quitting. Disk blocks may still be recoverable.

The deletion stops when the space’s download references can’t be removed. Before the database forgets the space, ``SpaceDirectory`` notes its identifier. That note leaves only when every setting named after the space is gone, so an interrupted or refused cleanup runs again at the next start. The list of spaces says when something is left.

The first ordinary space keeps its identity in a preference, with a receipt in the Keychain. If the preference is lost or changed, ``WindowSessions`` takes the space that the receipt names, or the only space there is. With several spaces and no receipt it opens a temporary session instead of guessing, because a new first space would hide the windows of the earlier one.

### Saved windows

Each space lists its windows in a preference. ``WindowRegistry`` treats a missing or damaged list as lost, never as empty, and finds the windows in the database again. Every window authenticates for its own space. If the list and the windows are both gone, pins come back from the last sync instead of disappearing from the other devices.

A window that can’t be read keeps its saved tabs when it closes. A window whose last write failed comes back with its pins only, because a closed tab must not return. Plume deletes a saved window only after another complete one holds the pins.


### Metadata bounds

Plume limits a saved space to 3 MiB before writing or decoding it. A space can hold up to 10,000 distinct site rules. Duplicate or malformed rules make the record invalid.

### Private windows

Use Shift-Command-N for a separate window. The sidebar shows Private with a mask. The window keeps its accessible identity with the sidebar hidden. The empty shelf reminds you that private pins last only for this window. A warning occupies the bottom edge only during unfinished downloads. Pins last until the window closes. The window group disables restoration. Closing cancels tab work, closes the views and clears the tab list. A second window starts with a different WebKit store and zoom table.

The private page factory has no ordinary registry, history writer, device permissions, extensions or file picker. Website JavaScript is on by default for HTTPS. Each window owns temporary site controls and a separate list of explicit downloads. Completed files retain quarantine. See <doc:DownloadsFlow>. The browser withholds exports and live suggestions. The command bar searches open tabs in this window. Submitted searches still go to the search provider and websites still see network requests.

### Chromium website data

Ordinary Release spaces keep website data unless you select temporary Chromium storage. Block third-party cookies in Chromium blocks other sites’ cookies, including ones set by scripts, while a site’s own subdomains, such as a separate sign-in host, keep theirs. Sign-ins survive quitting and reopening Plume: quitting waits briefly for Chromium to save its cookies. Use new pages after switching. Temporary sign-ins may end when the last page closes or the engine exits. Switching back exposes the previously saved store. A separate confirmed reset targets that saved profile, including all its sign-ins. Close Chromium tabs and check any pending removal after restarting. Preserve WebKit, other spaces, history, bookmarks and downloaded files.
