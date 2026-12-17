# Library

Plume keeps ordinary visits and bookmarks separate by space.

## Overview

The local storage layer supports history and bookmarks. Automatic history recording is off. The library interface comes later. A private session has no ordinary space identifier or tab store.

### Search and deletion

``LibraryEntry`` holds an HTTPS address, a bounded title, a date and an optional small picture. ``LibraryBlock`` packs up to 256 entries with a lowercase text index. Searches read index fields in batches, check matches against individual entries and return up to 100 results in reverse recording order. Queries run on ``LocalStorage`` away from the main actor.

Dates must fall within the supported deletion range. Plume checks the same 32 MiB limit when encoding and reading a block, including its pictures. Plume limits each search index to 4 MiB before scanning. Each collection checks decoded identifiers for duplicates before saving. Plume validates stored entries again when it reads a matching block. The app checks space ownership before a write through ``LibraryStore``.

History deletion removes matching entries, pictures and index text together in one save. It can target an exact authority and a time range starting at an inclusive date. Bookmarks and other spaces stay intact. Database deletion does not guarantee physical erasure of old disk blocks or change independent backups.

### Local backup

Quit Plume first. From Terminal run the Release executable inside the app with the single argument `--export-backup`. For an installed copy use `/Applications/Plume.app/Contents/MacOS/Plume --export-backup`. The result is `Plume.backup` in the app container’s Library/Application Support directory. Move the file somewhere private before another export. An existing file is never overwritten.

Export also registers the original profile when upgrading directly from a tab-only database.

Only restore a backup you trust. Use an empty installation before its first browser launch. Place the file at the same relative path in the new container and run the executable with `--restore-backup`. Launch normally afterward. Opening restored tabs can contact the saved sites.

The file contains ordinary tab addresses, library records, space metadata and script restrictions. It is unencrypted and limited to 128 MiB. Website sessions, permission grants, downloads and unsubmitted text stay out. Restore checks the format, rejects unsafe destinations and assigns fresh website profiles. It refuses an occupied database or existing profile or window preferences, even an empty window list.

The same save records the new profile and window identifiers. If the command stops before Plume registers them, the next launch or command fills in missing preferences. A later launch retires the record once both preferences have persisted. If recovery fails, the browser uses a temporary session with a storage warning and leaves the registry alone.
