# Library

Plume keeps ordinary visits and bookmarks separate by space.

## Overview

Ordinary Release windows remember completed top-level HTTPS loads. History keeps the host, path, visit time and title. It drops queries and fragments, so a link in history may reopen a different view. Paths and titles can still contain sensitive information. No page picture is taken for an automatic visit. A missing or unsafe title falls back to the host and port.

Private and Debug windows have no automatic recorder. Built-in pages, initial restoration, waking a tab and changes within a document do not add visits. Opening an approved link in a new child tab counts as a visit. The library interface comes later. Visits currently have no automatic expiration.

``LibraryModel`` holds a bounded queue and waits for outstanding saves on normal quit. Window restoration waits for any tab changes that arrive while visits are being saved. A failed save or full queue shows a warning. Browsing can continue. Missed visits are discarded. Drain the queue before deleting records.

### Protection on disk

``StorageCipher`` uses CryptoKit AES-GCM for entries, pictures, identifiers, search text and the separate saved tabs. Each field authenticates its purpose and owner. The database still reveals identifiers for spaces and windows, block counts, order, sizes, space names and script rules. WebKit manages its own website data separately.

The Mac Keychain holds the random 256-bit key. The database stores a reference and an authenticated check value. The first protected operation converts older active records and rebuilds the indexes in one save. A missing or inaccessible key stops protected reads and writes. Keep the original Keychain item. Older unencrypted files, database pages and backups can still contain readable records.

### Search and deletion

``LibraryEntry`` holds an HTTPS address, a bounded title, a date and an optional small picture. ``LibraryBlock`` packs up to 512 short text entries or 256 larger entries with a lowercase text index. Searches read index fields in batches, check matches against individual entries and return up to 100 results in reverse recording order. Queries run on ``LocalStorage`` away from the main actor.

Dates must fall within the supported deletion range. Plume checks the same 32 MiB limit when encoding and reading a block, including its pictures. Plume limits each search index to 4 MiB before scanning. Each collection checks identifiers for duplicates before saving. A single addition scans the authenticated list of canonical UUID strings. Batch writes compare decoded identifiers. Plume validates stored entries again when it reads a matching block. The app checks space ownership before a write through ``LibraryStore``.

History deletion removes matching entries, pictures and index text together in one save. It can target an exact authority and a time range starting at an inclusive date. Bookmarks and other spaces stay intact. Database deletion does not guarantee physical erasure of old disk blocks or change independent backups.

### Local backup

Quit Plume first. From Terminal run the Release executable inside the app with the single argument `--export-backup`. For an installed copy use `/Applications/Plume.app/Contents/MacOS/Plume --export-backup`. The result is `Plume.backup` in the app container’s Library/Application Support directory. Move the file somewhere private before another export. An existing file is never overwritten.

Export also registers the original profile when upgrading directly from a tab-only database.

Only restore a backup you trust. Use an empty installation before its first browser launch. Place the file at the same relative path in the new container and run the executable with `--restore-backup`. Launch normally afterward. Opening restored tabs can contact the saved sites.

The file contains ordinary tab addresses, library records, space metadata and script restrictions. New exports encrypt the entire archive and require the original local Keychain item to restore. Copying the file alone to another Mac will not transfer the library. Earlier plain JSON backups are accepted after validation and remain readable in their original files. The file limit is 128 MiB. Website sessions, permission grants, downloads and unsubmitted text stay out. Restore checks the format, rejects unsafe destinations and assigns fresh website profiles. It refuses an occupied database or existing profile or window preferences, even an empty window list.

The same save records the new profile and window identifiers. If the command stops before Plume registers them, the next launch or command fills in missing preferences. A later launch retires the record once both preferences have persisted. If recovery fails, the browser uses a temporary session with a storage warning and leaves the registry alone.
