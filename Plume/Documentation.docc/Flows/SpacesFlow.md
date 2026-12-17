# Spaces

Each space keeps its website data separate.

## Overview

The app gives each window a ``SpacesModel``. Its pages share cookies, caches and site storage. Ordinary windows currently use one initial space. Space management and private window controls are still to come.

### Opening a page

``WindowSessions`` keeps the initial Release profile identifier in app preferences. A missing, malformed or zero identifier starts a fresh profile. ``WebKitStorage`` opens only the requested store when creating a web view. The configuration selects the store before the view exists. A website cannot supply a profile identifier.

Debug browsing uses one in-memory session. Each private window needs a separate in-memory session and no tab store. Keep tab state, pictures and interaction history inside the originating space. See <doc:TabsFlow>.

### Local metadata

The first ordinary database access registers the existing profile in SwiftData. ``SpaceDetails`` stores a name, order and exact authorities for script restrictions. A returning profile retains its rules. Windows in the same ordinary space share a single in-memory script policy. Release persists blocks in the space metadata. Debug forgets them at quit. The offline restore command assigns fresh WebKit identifiers and remaps library references. See <doc:LibraryFlow>.

### Removing a profile

Close the space’s tabs and release every view before calling ``SpacesModel/remove()``. A live view blocks deletion. Once clearing starts, even a previously created engine cannot reopen the store. Plume clears all website data types, releases the store and asks WebKit to remove its identifier. WebKit can briefly keep the store in use. Plume retries three times, then reports failure so the caller can retry. Keep the space marked for removal until deletion succeeds.

This removes website data through WebKit. It does not erase separate tab records or promise secure erasure of disk blocks.

### Metadata bounds

Plume limits a saved space to 3 MiB before writing or decoding it. A space can hold up to 10,000 distinct site rules. Duplicate or malformed rules make the record invalid.
