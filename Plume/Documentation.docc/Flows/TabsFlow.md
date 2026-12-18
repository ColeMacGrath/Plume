# Tabs

Each window keeps a list of destinations and loads only the selected one at launch.

## Overview

Press Command-T to open a new article. Command-9 focuses the sidebar. Use the up and down arrows to switch tabs and Escape to leave the list. Option-Command-P pins or unpins the current tab. Option-Command-K closes it. Choose a closed pin from the list, or press Shift-Command-T when only closed pins remain.

### The sidebar

The Personal space shows pins above a thin line and other tabs below it. Drag within the list to reorder. Drop above the line to pin. The drag stays inside this window without a system pasteboard item. Closed pins are gray. Click one to reopen it. Use the context menu to unpin a closed destination and remove it without opening it. Dragging a closed pin out of its group has no effect. The header controls act on the selected tab even if it has scrolled out of view. Pinning or unpinning that tab scrolls to its new position.

The sidebar uses one lazy row per stable tab identity. Each tab keeps an independent ``PageDecoration`` in memory. Only its title and icon readers need to update when a website changes its title or supplies an image. Restoring a window uses the authority until the page loads. The Downloads button shows transfers for this space. The split button is unavailable until two pages can share a window.

A link opened through the website panel is indented beneath its root in the ordinary list. Related tabs of a pin start below the pinned group. Moving a related tab detaches it. A child shares its root with any links opened from it. Removing a root detaches its children. Grouping lasts for this window session.

### Hide and reveal

Choose Hide Sidebar in View, click the sidebar symbol or press Control-Command-S. The document fills the window. Pause at the left edge to bring the sidebar over the page. Moving away closes it unless you are editing the address or using the list from the keyboard. Choose Show Sidebar to reserve its width again.

Command-L opens the field and Command-9 opens the tab list even when the sidebar is hidden. The temporary panel follows the focused window. Each new window starts with a fixed sidebar.

``SidebarPresentation`` separates the fixed column from the temporary panel. ``SidebarTracking`` tracks entry and exit in just two regions of the key window. A cancelled pause cannot reveal the panel. The button and shortcut request the same slide. The three standard AppKit controls stay together when the glass changes on window activation. For a fixed toggle, ``SidebarViewport`` updates the live page width with the panel. An immediate reversal starts from the current width. Hover leaves the document and its width in place. A page request prevents the panel from opening over the controls. ``SidebarCommands`` supplies shortcuts to the active window when the underlying controls are absent.

### Lifetime

``TabsModel`` keeps an open page while another tab is selected. After five minutes away, the model checks whether the page can sleep. Keep awake exempts a tab. Exempt tabs have no timer. A busy page stays live until a new idle period or a change of destination schedules a fresh check. An unsent address draft, playback, camera or microphone capture, possible edits, a failed check or an unfinished load prevent sleep. Even an empty field, embedded frame or shadow component keeps a page awake. Websites with more than 50,000 elements stay live. On macOS 26 websites stay awake because Plume cannot rule out closed components.

Sleeping releases the web view. Selecting the tab creates a fresh view. Pages with website scripts enabled stay awake because their drafts can exist only in JavaScript memory. Ordinary tabs reload from the checked address without replaying opaque interaction state, so new rules apply before content runs. Sessions with scripts permanently off can reuse interaction state in memory. Before revealing the same destination, Plume asks it to return to the saved scroll position. A change of layout can limit how far it can scroll. A temporary picture covers the load for up to two seconds, disappears when you switch away or the destination changes and accepts no input. The four most recent sleeping tabs with pictures can retain them.

### Closing and quitting

Retrying a failed page carries unsent address text into the replacement page in memory. Closing a tab forgets the draft and releases its page. A pin retains the destination until you reopen it, unpin it and close the tab. Closing the window removes the whole list, even after a failed read. Until deletion succeeds, the registry marks the window identifier for removal. Plume retries at launch and never restores a marked window. When you quit, ``WindowSessions`` waits for outstanding writes. If a page commits while another window or history is saving, Plume waits for that new tab write too. Each failed nonempty tab list gets one retry. If navigation replaces that list during a retry, the new list has its own retry. Only a window with unsaved changes after that retry is marked for removal. macOS controls restoration of the window frame and position according to the system setting. Scene storage contains only an opaque identifier. Each returning window can reclaim one list by that identifier. A stale or duplicate identifier opens a fresh list. Only a window without an identifier can claim the first unassigned list.

Release saves ordinary tabs through ``LocalTabStore``, the tab interface of the shared local database. Startup and offline export both use ``WindowRegistry`` to remove duplicates and exclude pending deletions regardless of identifier capitalization. See <doc:LibraryFlow>. Only tab identities, addresses, pin and sleep preferences, closed pins and the selection survive quitting. Restoring a website makes a fresh request. WebKit’s back and forward list and unsaved edits can be lost. Plume encrypts saved tab destinations separately from the visit log. Cookies in the same space may keep a site signed in. See <doc:SpacesFlow>. Debug windows use memory only outside the isolated relaunch test. A storage failure displays a warning and leaves the window usable. Plume retries a failed save at quit. If this also fails, it marks the stale window for removal only after quit is confirmed, so a closed site cannot reopen. The quit warning removes the tab list and download controls until the decision ends. The selected tab and its page stay in memory. Canceling a quit warning lets a later save recover the session.
