# Tabs

Each window keeps its pins closed until you choose one on the start page or in the sidebar.

## Overview

A blocked first HTTPS request keeps a retry address in the page until it closes. Try again opens that address in the original engine. The tab and history receive the address only after a successful navigation.

Right-click an ordinary HTTPS pin and choose Edit Pin. The sheet shows the original site. Enter a name of up to 64 Unicode scalars or leave it empty for the default. Choose Image accepts a single PNG, JPEG or HEIC up to 8 MB. Use Website Icon clears the custom image. Reset restores both defaults when you choose Save. Escape cancels. You can edit a closed pin without opening it. Unpinning removes both choices.

Eligible HTTPS pins can arrive closed through <doc:SyncFlow>.

A bell marks a tab with active alerts. The tab itself carries the spoken state so the icon adds no extra stop. See <doc:SiteNotificationsFlow>.

Press Command-T for the <doc:CommandBarFlow> and Return with no text for the native <doc:StartPageFlow>. Command-1 through Command-8 select open tabs from the top of the sidebar. Command-9 selects the last open tab, even with more than nine. Count sleeping tabs and open pins, skip closed pins and empty split sides, and count a pair from left to right. A missing position leaves the selection alone. Control-Command-9 focuses the sidebar. Use the up and down arrows to switch tabs and Escape to leave the list. Option-Command-P pins or unpins the current tab. Hover over an open or sleeping row to close it at the trailing edge. Command-W closes the current page, returning to Start after the last page. Another Command-W closes the empty window. Sleeping tabs count as open. Closed pins do not. Option-Command-K is a customizable shortcut that keeps the window open. Choose a closed pin from the list, or press Shift-Command-T when only closed pins remain.

### The sidebar

A Chromium call can keep its tab awake. The window holds a weak reference to that page so it can show the verified site and End call above the list, including on a start tab. The control disappears with the sidebar. Switching spaces stops the call. See <doc:SitePanelFlow>.

The footer keeps New tab on the left and only shows Downloads while there are entries. Command-T still opens the command bar. Drag to split or use Tabs → Split view.

Files opened from Finder use a document icon and the filename. Switch tabs without losing the page’s current state. Closing the tab releases its file and folder access. Local documents stay out of saved sessions, pins, split view, Undo Close Tab and sync. See <doc:SettingsFlow>.

A puzzle piece identifies a temporary settings tab from <doc:ExtensionsFlow>. It stays open while you switch tabs. It cannot be pinned, restored, reopened after closing or used in split view.

Opening the first pin on a fresh shelf selects its existing row. Returning to that shelf creates a start tab only if there is room. Later returns reuse that tab while it remains empty.

Each ordinary space shows its own pins above a thin line and other tabs below it. Drag within the list to reorder. Drop above the line to pin. The drag stays inside this window without a system pasteboard item. Closed pins are gray. The sidebar and shelf share a local name when the title is missing or an address. The address field, row menu and accessibility hint keep the actual site. Click one to reopen the address saved at pin time. When you pin a page, Plume also keeps the displayed name, up to 64 Unicode scalars. The sidebar and shelf keep that name during later visits. Older pins and pins received from iCloud use the original site name if a local title is missing. The address bar and site information still identify the current page. Closing the tab returns the pin to its saved address. Unpin and pin again to change the saved name and destination. Use the context menu to unpin a closed destination and remove it without opening it. Dragging a closed pin out of its group has no effect. The header closes the selected tab even if it has scrolled out of view. Use a row’s context menu or Tabs to pin or unpin. Tabs → Keep awake prevents Plume from putting that tab to sleep. It leaves Mac sleep settings alone. Pinning or unpinning that tab scrolls to its new position.

The sidebar uses one lazy row per stable tab identity. When commands, Peek, All Tabs or the recent switcher cover the list, SwiftUI hides the controls. On macOS 27.3 the underlying scroll area still reported a parent that no longer included it. ``CoveredTabList`` removes that native area from accessibility until dismissal. Rows stay mounted so the list keeps its place. Each tab keeps an independent ``PageDecoration`` in memory. Only its title and icon readers need to update when a website changes its title or supplies an image. Pins without a saved name, including those from older versions and other Macs, can fall back to a name derived from their host. Missing icons show the first letter of the page name, falling back to the site without a leading www. An ordinary pin can restore its small image from the encrypted local tab record. Its image never controls navigation. See <doc:Security>. Rest the pointer over a different tab for 400 milliseconds to see its title and host. An eligible page can also show a temporary picture. Hover never opens the page or sends a request. Private windows, the visible pages, extension settings and active drags have no hover card. The Downloads button appears while the list has entries, including paused and failed transfers. Drop at a row’s top or bottom edge to reorder. Drop on the center of another row to make a split. A group displays its two rows together at the earlier tab’s position. A pin keeps its place in the saved list even when grouped with an ordinary tab. Each header has separate Swap sides and Ungroup controls. You can open a different tab without replacing either member. A single page dropped on the canvas waits for a second drag. Drop onto the group in the sidebar to fill it, or onto the page to choose either side. Dragging never exports a URL or wakes a page before release. See <doc:BrowserFlow>.

A link opened through the website panel is indented beneath its root in the ordinary list. Related tabs of a pin start below the pinned group. Moving a related tab detaches it. A child shares its root with any links opened from it. Removing a root detaches its children. Grouping lasts for this window session.

### All tabs

Use Shift-Command-Backslash or pinch inward on an unzoomed page. The first change chooses page zoom or the tab grid for that gesture. Lift halfway through the inward movement to open the grid. Reverse before lifting to return. A pinch that starts above 1× stays with zoom. Use arrows and Return, click a card, or spread two fingers to reopen the highlighted tab. Escape leaves the selection unchanged. Choosing a card switches tabs behind the grid before it starts to disappear, so the previous document stays covered.

``TabGrid`` lays out four to nine cards at a time in sidebar order, including closed pins. Each visible card uses ``TabPicture`` to request one small image of an eligible ordinary HTTPS document. Plume uses a tile on macOS 26 and on pages with shadow roots or sensitive controls. This includes hidden and search fields marked for sign-in, card details or verification codes. A script-enabled tab may contribute a picture without qualifying for sleep. A sleeping tab can supply its existing picture without waking up. Plume checks a website against the same preview rules before saving that picture in memory. A site can sleep without an image. Live captures stay in memory until the card disappears or its document changes. A preview can reveal account details. If an image is unavailable, the card shows a local badge and origin. Private cards use a mask and position only. The sidebar still lists the window’s tabs. A permission question takes precedence over the overview.

### Page color

``SidebarTint`` reads the visible page’s ``PageDecoration``. The engine samples the optional theme color once when the document finishes. It ignores subsequent animation and scrolling. A missing theme leaves the space color alone. The next committed document clears the sample. No screenshot, script or network request is needed.

### Hide and reveal

Choose Hide Sidebar in View, click the sidebar symbol or press Command-S. The document fills the window. Pause at the left edge to bring the sidebar over the page. Moving away closes it unless you are editing the address or using the list from the keyboard. Choose Show Sidebar to reserve its width again.

Command-L opens the field and Control-Command-9 opens the tab list even when the sidebar is hidden. The temporary panel follows the focused window. Each new window starts with a fixed sidebar.

``SidebarPresentation`` separates the fixed column from the temporary panel. ``SidebarTracking`` tracks entry and exit in just two regions of the key window. A cancelled pause cannot reveal the panel. The button and shortcut request the same slide. The three standard AppKit controls stay together when the glass changes on window activation. For a fixed toggle, ``SidebarViewport`` updates the live page width with the panel. An immediate reversal starts from the current width. Hover leaves the document and its width in place. A page request prevents the panel from opening over the controls. ``SidebarCommands`` supplies shortcuts whether the sidebar is visible or hidden. See <doc:SettingsFlow>.

### Lifetime

A new tab has no web page or sleep check. When only closed pins remain, the window shows the start page and creates a tab on submission. A typed address replaces the blank destination only when it commits.

``TabsModel`` keeps an open page while another tab is selected. After five minutes away, the model checks whether the page can sleep. Keep awake exempts a tab. Exempt tabs have no timer. A busy page stays live until a new idle period or a change of destination schedules a fresh check. An unsent address draft, playback, camera or microphone capture, possible edits, a failed check or an unfinished load prevent sleep. Even an empty field, embedded frame or shadow component keeps a page awake. Websites with more than 50,000 elements stay live. On macOS 26 websites stay awake because Plume cannot rule out closed components.

Sleeping releases the web view. Selecting the tab creates a fresh view. Pages with website scripts enabled stay awake because their drafts can exist only in JavaScript memory. Ordinary tabs reload from the checked address without replaying opaque interaction state, so new rules apply before content runs. Sessions with scripts permanently off can reuse interaction state in memory. Before revealing the same destination, Plume asks it to return to the saved scroll position. A change of layout can limit how far it can scroll. A temporary picture covers the load for up to two seconds, disappears when you switch away or the destination changes and accepts no input. The four most recent sleeping tabs with pictures can retain them.

### Opening and closing links

Command-click a secure link or choose Open Link in New Tab from its context menu. The child stays asleep and the current document stays selected. Selecting the child makes its first request. The menu keeps a single checked destination for that document. A click on a closed pin wakes it. Rest the pointer on another open row for 400 milliseconds to see its title and site. On macOS 27, eligible ordinary pages can show a temporary picture even with safe components or readable frames. Leaving the row discards it. Hover over an open row to close it at the trailing edge. The visible row uses an AppKit tracking area because SwiftUI hover missed the draggable button on macOS 27.3. It receives only boundary crossings.

### Closing and quitting

Retrying a failed page carries unsent address text into the replacement page in memory. Closing a tab forgets the draft and releases its page. An ordinary window holds up to ten close operations in its own undo manager. Reopening selects a still-closed pin or inserts the last committed destination near its original row. This history stays in memory until window shutdown. A pin retains the destination until you reopen it, unpin it and close the tab. Closing the window or confirming quit keeps only its pinned HTTPS destinations and eligible icons in that space. They return closed, with no selected page, live group or automatic page request. Without eligible pins the entire list is removed. While the close write is pending or failed, the registry marks the old list for removal. Plume retries at launch and never restores a marked window. When you quit, ``WindowSessions`` waits for outstanding writes. If a page commits while another window or history is saving, Plume waits for that new tab write too. Each failed nonempty tab list gets one retry. If navigation replaces that list during a retry, the new list has its own retry. Only a window with unsaved changes after that retry is marked for removal. macOS controls restoration of the window frame and position according to the system setting. Scene storage contains only an opaque identifier. Each returning window can reclaim one list by that identifier. A stale or duplicate identifier opens a fresh list. Only a window without an identifier can claim the first unassigned list.

Release saves ordinary tabs through ``LocalTabStore``, the tab interface of the shared local database. Startup and offline export both use ``WindowRegistry`` to remove duplicates and exclude pending deletions regardless of identifier capitalization. See <doc:LibraryFlow>. Saved tabs include identities, addresses, pin and sleep preferences, closed pins, eligible pin thumbnails, inactivity dates and the selection. A fresh window also filters older snapshots to closed pins before making any page. Selecting a closed pin makes a fresh request. WebKit’s back and forward list and unsaved edits can be lost. Plume encrypts saved tab destinations separately from the visit log. Cookies in the same space may keep a site signed in. See <doc:SpacesFlow>. Debug windows use memory only outside the isolated relaunch test. A storage failure displays a warning and leaves the window usable. Plume retries a failed save at quit. If this also fails, it marks the stale window for removal only after quit is confirmed, so a closed site cannot reopen. The quit warning removes the tab list and download controls until the decision ends. The selected tab and its page stay in memory. Canceling a quit warning lets a later save recover the session.

### Recent tabs

Hold Control and press Tab to move through this window's recently selected tabs. Add Shift to reverse. Release Control to select or press Escape to cancel. The order stays fixed throughout the gesture. Restored tabs without a recent visit follow in sidebar order. An ordinary card uses the same temporary picture rules as All Tabs and sidebar hover. Private cards show only a mask and position.

### Archive sleeping tabs

Open Archived tabs in the Library menu. The interval applies to all ordinary spaces. Never is the default. Select 7, 14, 30 or 90 days to opt in. Plume checks on activation, when opening a space and when leaving the library. It uses no cleanup timer. The encrypted tab record keeps the time the tab last left the foreground. Older tabs without a date remain until visited and left again.

Plume skips private windows, pins, kept tabs, split pairs, live pages, local content and links containing queries or fragments. It writes the eligible group before removing unchanged rows and releases thumbnails. Children of a removed parent become independent rows. An interrupted write can leave both copies. See <doc:LibraryFlow>.

### Trackpad feedback

The overview requests a single general tap at the first halfway crossing inward or when spreading past 1.12× on a ready grid. Request it during contact because AppKit may suppress feedback after lift. Release still decides whether to open the highlighted card. Cancelling or reversing never triggers a second tap. Native drop handlers request an alignment tap only after the tab actually changes position or enters a split. No gesture feedback is attached to page-driven changes. See <doc:Look>.
