# Library

Plume keeps ordinary visits and bookmarks separate by space.

## Overview

A confirmed <doc:BrowserFlow> request can add a bookmark only in the named active ordinary space. No library search is shared.

Optional <doc:SyncFlow> shares bookmarks without pictures. History and archives stay local.

Ordinary Release windows remember completed top-level HTTPS loads. History keeps the host, path, visit time and title. On the built-in search pages for Google, DuckDuckGo and Brave Search it also keeps the search term so you can reopen the results. Older visits without terms stay unchanged. History drops other query parameters and all fragments, so filters and page positions can change. Paths, titles and search terms can contain sensitive information. No page picture is taken for an automatic visit. A missing or unsafe title falls back to the host and port.

Private and Debug windows have no automatic recorder. Built-in pages, initial restoration, waking a tab and changes within a document do not add visits. Opening an approved link in a new child tab counts as a visit. In Debug, manual bookmarks and sample visits use a separate collection that ends at quit. Visits currently have no automatic expiration.

``LibraryModel`` holds a bounded queue and waits for outstanding saves on normal quit. Window restoration waits for any tab changes that arrive while visits are being saved. A failed save or full queue shows a warning. Browsing can continue. Missed visits are discarded. Drain the queue before deleting records.

### Browse a space

``SearchField`` presents a single editable search box to assistive technology. Its local editor preserves typed punctuation and leaves composition to the input method. Escape closes the sheet when composition has ended.

On iPhone and iPad a bookmark opens in a form with Cancel and Save in the toolbar. A deletion opens a compact confirmation that grows with its contents. Both Mac versions keep the buttons beneath the fields.

The Library sheet keeps the underlying browser out of the reading order. Search and the result list have separate accessible names. The archive interval uses the same five choices and preference as Settings. Search disables automatic corrections so the system leaves typed addresses intact.

Open the Library menu. Shift-Command-H opens history and Shift-Command-B opens bookmarks. Command-D starts a new bookmark. Its editor can start from a committed secure site. Check the whole address, including any query or fragment, before saving. Type an optional folder name to group bookmarks and search by that name. The <doc:CommandBarFlow> searches these records locally and leaves room for both a bookmark and a recent visit even when many tabs match.

``LibraryBrowser`` requests 40 matches and one lookahead record per page. Each page names the entry it ended with, and Older continues after that entry. A visit added or deleted meanwhile neither repeats nor hides another, and a page deep in the history costs as much as the first one. Newer returns to the pages already seen. A new search starts at the beginning and cancels earlier work. On iPhone and iPad the list grows as you scroll and offers Try again when the next part can’t be read. Edits and deletions compare the complete saved bookmark with the version originally presented. Reopen the library to see changes from another window.

### Protection on disk

``StorageCipher`` requires a 256-bit key and uses CryptoKit AES-GCM for entries, pictures, identifiers, search text and the separate saved tabs. Each field authenticates its purpose and owner. The database still reveals identifiers for spaces and windows, block counts, order and sizes. A space’s name, color, icon, position and site choices are sealed in one block, tied to that space. WebKit manages its own website data separately.

The Mac Keychain holds the random 256-bit key. The database stores a reference and an authenticated check value. A populated database needs a verified storage identity. Leave unsupported data in place. A missing or inaccessible key stops protected reads and writes. Keep the original Keychain item. Older unencrypted files, database pages and backups can still contain readable records.

### Search and deletion

``LibraryEntry`` holds an HTTPS address, a bounded title, a date and an optional small picture. ``LibraryBlock`` packs up to 512 short text entries or 256 larger entries with a lowercase text index. Searches read index fields in batches, check matches against individual entries and return up to 100 results in reverse recording order. Queries run on ``LocalStorage`` away from the main actor.

Dates must fall within the supported deletion range. Plume checks the same 32 MiB limit when encoding and reading a block, including its pictures. Plume limits each search index to 4 MiB before scanning. Each collection checks identifiers for duplicates before saving. A single addition scans the authenticated list of canonical UUID strings. Batch writes compare decoded identifiers. Plume validates stored entries again when it reads a matching block. The app checks space ownership before a write through ``LibraryStore``.

History deletion removes matching entries, pictures and index text together in one save. It also empties the closed tabs that Undo Close Tab could reopen in every window of this space, whichever visits were deleted, because they keep addresses in memory. It can target an exact authority and a time range starting at an inclusive date. Bookmarks and other spaces stay intact. Database deletion does not guarantee physical erasure of old disk blocks or change independent backups.

Use the menu on a visit to remove one entry or **all visits to that exact host and port**. A separate unchecked choice can also clear the matching WebKit group. The displayed group can include other subdomains and ports. This can sign you out. Active pages can save data again. Plume reports a partial result if it cannot confirm removal after erasing history. Time-based clearing affects all sites in this space, including results outside the current search. It leaves website data intact.

### Local backup

Quit Plume first. From Terminal run the Release executable inside the app with the single argument `--export-backup`. For an installed copy use `/Applications/Plume.app/Contents/MacOS/Plume --export-backup`. The result is `Plume.backup` in the app container’s Library/Application Support directory. Move the file somewhere private before another export. An existing file is never overwritten.

The command and the browser hold the same lock in the storage folder. Open copies of Plume share it, and a command needs it alone, so an export or a restore never runs beside an open browser. A browser that starts during a command waits for it to finish.

The export takes every window that a space lists. If a list is lost, it takes every saved window that authenticates for that space. The result names the number of saved windows that belong to no open space, because the file leaves them out. A window that may only bring back its pins exports nothing else.

Plume recognizes a database from before encryption only to leave it alone. Neither the browser nor an export opens one, and ``LocalMigration`` stops before anything changes. Never try old data with your only copy. Duplicate the container first and open the duplicate with an isolated build.

Only restore a backup you trust. Use an empty installation before its first browser launch. Place the file at the same relative path in the new container and run the executable with `--restore-backup`. Launch normally afterward. Opening restored tabs can contact the saved sites.

The file contains ordinary tab addresses, library records, space metadata and script restrictions. An export with secondary windows uses version 2. Import remaps owners to fresh profiles before sealing their tabs again. Recovery checks the owner of each secondary window before publishing it. New exports encrypt the entire archive and require the original local Keychain item to restore. Copying the file alone to another Mac will not transfer the library. Normal restore requires an authenticated archive. Plume refuses unencrypted backups. The file limit is 128 MiB. Website sessions, permission grants, downloads and unsubmitted text stay out. Restore checks the format, rejects unsafe destinations and assigns fresh website profiles. It refuses an occupied database or existing profile or window preferences, even an empty window list.

The same save records the new profile and window identifiers. The browser enters SwiftUI before waiting for storage. ``BrowserLaunch`` makes an existing profile available immediately when both preferences are present. Otherwise, all windows wait for a single recovery read before registering a space or loading a provider. Incoming links stay in a bounded, memory-only queue for their receiving ordinary window. If the command stops before Plume registers them, the next launch or command fills in missing preferences. A later launch retires the record once both preferences have persisted. If recovery fails, the browser uses a temporary session with a storage warning and leaves the registry alone.

### Archived tabs

This collection uses the same encrypted index and per-space key context as visits. Each record holds a destination, short title and archive date. Type a title or site and choose a row to open a fresh tab. The archived entry is removed after the window saves. If a second write fails, the archive can retain a copy. Each archived tab gets its identity from the space, the tab, the time it fell asleep and its address, so archiving it again after an interruption doesn’t list it twice. The trash action deletes just that copy. Clearing history by site or interval removes corresponding archived records in the same transaction. The interval uses the archive date. Separate backups still contain their original records.
