# Sync with iCloud

Share saved destinations between personal Macs using the same iCloud account.

## Overview

Open Settings → General and enable Sync with iCloud on each Mac. It starts off. Sync now asks for an immediate comparison. The date updates only after a successful comparison and local save. Turning the switch off stops future transfers on that Mac and leaves the existing copies in place.

### Moving from a test build

Each database has a separate switch, success date and encrypted comparison copy. On each Mac, open Settings → General and turn on sync in the new build. If Plume asks where you last synced successfully, choose Development for the previous Xcode test build or Production for a previous distributed build. Cancel if unsure. The choice identifies the older copy and never changes the signed destination.

When the databases differ, Plume keeps the old account check but starts a fresh comparison. It merges this Mac’s saved items with the destination, creating a private collection only if needed. The old encrypted checkpoint remains intact. When the databases match, Plume continues from the previous revision. After a successful comparison, future syncs use the new checkpoint.

### What travels

Space names, order and colors, eligible HTTPS pins, bookmarks including folders, and exact domains routed to ordinary spaces can travel. Saved URLs can contain private paths, queries or fragments. Common sign-in and payment routes are excluded from pins. Received pins stay closed. Opening one uses the receiving Mac’s own website session.

Only the address saved when pinning travels with a pin. Saved pin names stay on the Mac that recorded them. The receiving Mac shows a stable name derived from the original website, even while you browse elsewhere in that tab. Navigating inside an open pin does not rewrite it. History, archived and unpinned tabs, pictures, private windows, browser-app destinations, script settings, HTTP exceptions, autoplay choices, permission grants, extensions and cookies stay local.

### Offline changes

Plume compares each copy with the last accepted collection on this Mac. It keeps independent edits. Removing a bookmark, pin or rule wins over a stale edit. The saved server value wins when both edit the same property. A stale server change tag prevents the entire write. Use Sync now after reconnecting or resolving a conflict. Only a network-unavailable error asks you to come back online. If a previously synced collection disappears, Plume pauses rather than replacing it. A remote space removal never silently deletes this Mac’s website data. Review the space on this Mac before removing it locally. Conflicting names, an open pin whose saved destination changed or a conflicting local browser rule can also pause sync.

### Account and limits

The private database stores one encrypted field. Apple handles device trust and key recovery through iCloud Keychain. Keep access to the original account. A changed account, missing previously acknowledged record, older revision or unsupported format stops the exchange. The local comparison copy is encrypted using the ordinary database key. No passwords or key material move through Plume’s own exchange.

The encoded collection must fit in 750,000 bytes. There is no partial cloud upload for a larger library. Changes coalesce for three seconds. Activation schedules a comparison. There is no continuous polling or background notification subscription.

### Build and check

The optional Release build needs an individual team provisioned for the private container. Its ignored Local.xcconfig selects the cloud entitlements and defines PLUME_CLOUD for Release. Debug uses a disposable service only in UI tests. Both Macs must use the same CloudKit environment. Development and production databases are separate. Sign a build for each Mac and verify the CloudKit schema before distribution. Production requires the PlumeCollection record type and its encrypted bytes field named sealed. Deploying the schema leaves records in Development. Plume creates the private PlumeSync zone during first sync.

On two Macs enable sync, wait for the same baseline, disconnect both, add a different bookmark on each and remove an existing pin on one. Reconnect, use Sync now on each Mac and check the first again. Verify both bookmarks and the removal, then relaunch to check that the remaining pins are closed.
