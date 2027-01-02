# Sync with iCloud

Share saved destinations across your Mac, iPhone and iPad using the same iCloud account.

## Overview

Sync with iCloud starts on in builds that are provisioned for it. The first window says so once, before anything leaves the device. ``SyncNotice`` offers OK and Turn off, and only a button answers it. The first window in front claims it and keeps it until the answer, because on the Mac the notice makes its own window inactive. Change the choice later in Settings → General. Someone who had already chosen isn’t asked again. Sync now asks for an immediate comparison. The date updates only after a successful comparison and local save. Only Plume can turn the switch on. If its saved position was changed by something else, sync stays off until you choose again. Turning the switch off stops future transfers on that Mac and leaves the existing copies in place.

### Moving from a test build

The signature selects the database. If the signing profile doesn’t clearly name one of them, sync stays off instead of guessing. Each database has a separate switch, success date and encrypted comparison copy. On the first Mac, accept the notice or choose Sync now in Settings → General. Wait for Last synced before doing the same on another Mac.

An older copy without a database label still verifies the account. Plume ignores its revision and starts a fresh comparison using the local saved items. Existing items in the destination merge with local items. A first sync can create a missing private collection. Once this database has synced, Plume checks its own revision and pauses if that copy disappears. Keep your local data and check the original iCloud account if that happens.

Plume also remembers in the Keychain which copy it compared last. If Plume’s preferences were deleted, sync pauses instead of taking the collection for a new one. Turn sync off and on again to start over. Items on both sides merge, and nothing is removed. An older copy put back in their place also pauses sync, and stays refused.

### What travels

Space names, order, colors and icons, eligible HTTPS pins, bookmarks including folders, and exact domains routed to ordinary spaces can travel. Saved URLs can contain private paths, queries or fragments. Common sign-in and payment routes are excluded from pins. A pin that Edit Pin moves to one of them stays on this Mac and goes away on the others. Received pins appear closed in every open window of their space. Opening one uses the receiving Mac’s own website session. A pin is sent once, however many windows show it.

Update all devices before customizing a pin. A custom name or thumbnail requires version 2 of the encrypted collection. The first sync with additional image detail upgrades it to version 3. Saving a new space color or icon requires version 4. This includes a custom color, even if it looks like a preset. The original five presets by themselves still use the earlier formats. Icon, color and name changes merge independently. Clearing the last custom choice keeps the newer format. Older apps pause sync until updated. Plume refuses a return to an earlier format even if the revision increases. The CloudKit record type and field stay the same.

The saved address and any name or picture explicitly chosen in Edit Pin travel together. Plume sends a 32 × 32 thumbnail and, when space allows, the same 112 × 112 or 192 × 192 pixels the original device displays. Sync the device with the sharp copy to update pins that already have the smaller thumbnail. To add detail beyond the best remaining copy, choose the original image again on a Mac.

A matching thumbnail alone never replaces a sharper copy. Changing or clearing the picture takes precedence over adding detail to the old picture. When another Mac changes the address of a pin that is open here, the open page stays and the pin uses the new address the next time it opens. The original image file, automatic site icons and automatic titles stay local. If no name was chosen, a new Mac derives a stable name from the original website, even while you browse elsewhere in that tab. Navigating inside an open pin does not rewrite it. History, archived and unpinned tabs, page previews, private windows, browser-app destinations, script settings, HTTP exceptions, autoplay choices, sites that save files without asking, permission grants, extensions and cookies stay local.

### Offline changes

Plume compares each copy with the last locally accepted collection. It keeps independent edits, including a name change on one Mac and an image change on another. Removing a bookmark, pin or rule wins over a stale edit. The saved server value wins when both edit the same property. A stale server change tag prevents the entire write. Use Sync now after reconnecting or resolving a conflict. Only a network-unavailable error asks you to come back online. If a previously synced collection disappears, Plume pauses rather than replacing it. Sync waits while a window of the space opens, closes or can’t save. A window that only ever showed the start page has no saved tabs, and sync treats it as one without pins. If a space remembers closed windows but no window has saved tabs, and the last sync knew pins there, sync pauses until a window saves a tab again. Lost tabs must not delete the pins of every device. On iPhone and iPad a closed window keeps its open tabs beside the pins it receives. A remote space removal never silently deletes local website data. Review the local space before removing it locally. Conflicting names, an open pin whose saved destination changed or a conflicting local browser rule can also pause sync.

### Account and limits

The private database stores one encrypted field. Apple handles device trust and key recovery through iCloud Keychain. Keep access to the original account. A changed account, missing previously acknowledged record, older revision or unsupported format stops the exchange. The local comparison copy is encrypted using the ordinary database key. No passwords or key material move through Plume’s own exchange.

The encoded collection must fit in 750,000 bytes. All saved items and compact thumbnails come first. Plume considers pictures in space and pin order, keeping up to ten display copies that fit. If the items and thumbnails alone are too large, nothing uploads. Changes coalesce for three seconds. Activation schedules a comparison. There is no continuous polling or background notification subscription.

### Build and check

For a local Release build, use an individual team provisioned for the container. One line in the ignored Local.xcconfig, `PLUME_DIRECT_CLOUD[config=Release] = YES`, chooses the cloud entitlements and the code for the direct Mac app. The Plume scheme adds it by itself when Xcode has a current development profile here for Plume’s own identifier and container. That profile says nothing about the App Store version, so the line doesn’t reach it. To try sync there, set `PLUME_ENTITLEMENTS[config=Release] = Plume/PlumeCloud.entitlements` and add `PLUME_CLOUD` to `SWIFT_ACTIVE_COMPILATION_CONDITIONS[config=Release]`, after `$(inherited)`. Both apply to every target, so the profiles for iPhone, iPad and Mac must all have the container. Published builds define PLUME_CLOUD independently and embed a matching Developer ID profile in the browser. Each environment has its own notice and switch. Debug uses a disposable service only in UI tests. Both Macs must use the same CloudKit environment. Development and production databases are separate. Sign a build for each Mac and verify the CloudKit schema before distribution. Production requires the PlumeCollection record type and its encrypted bytes field named sealed. Deploying the schema leaves records in Development. Plume creates the private PlumeSync zone during first sync.

On two Macs enable sync, wait for the same baseline, disconnect both, add a different bookmark on each and remove an existing pin on one. Reconnect, use Sync now on each Mac and check the first again. Verify both bookmarks and the removal, then relaunch to check that the remaining pins are closed.

### Routing for sync

Send nothing before the person has answered ``SyncNotice``. `SealedSwitch.isUndecided` tells a new installation from a choice that something else removed, and only a new one starts on. Pause Plume’s own sync operations while a protected route cannot be established. Settings → Privacy offers a separate confirmation for Apple’s ordinary iCloud connection, which can reveal a network address to Apple. The kill switch always pauses sync. Preserve local edits during a pause or failed account check. Apple manages recovery and Advanced Data Protection. No Plume recovery key is issued.
