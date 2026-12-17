# Spaces

Each space keeps its website data separate.

## Overview

The app gives each window a ``SpacesModel``. Its pages share cookies, caches and site storage. Ordinary windows currently use one initial space. Space management and private window controls are still to come.

### Opening a page

``WindowSessions`` keeps the initial Release profile identifier in app preferences. A missing, malformed or zero identifier starts a fresh profile. ``WebKitStorage`` opens only the requested store when creating a web view. The configuration selects the store before the view exists. A website cannot supply a profile identifier.

Debug browsing uses one in-memory session. Each private window needs a separate in-memory session and no tab store. Keep tab state, pictures and interaction history inside the originating space. See <doc:TabsFlow>.

### Removing a profile

Close the space’s tabs and release every view before calling ``SpacesModel/remove()``. A live view blocks deletion. Once clearing starts, even a previously created engine cannot reopen the store. Plume clears all website data types, releases the store and asks WebKit to remove its identifier. WebKit can briefly keep the store in use. Plume retries three times, then reports failure so the caller can retry. Keep the space marked for removal until deletion succeeds.

This removes website data through WebKit. It does not erase separate tab records or promise secure erasure of disk blocks.
