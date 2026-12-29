# Link rules

Choose where an exact domain opens when another app sends a link to Plume.

## Overview

A confirmed <doc:BrowserFlow> request can add a new exact domain for an existing space. It cannot replace a rule or target an external application.

Choose Settings → Links or Library → Link rules. Both open the same pane. Enter a domain such as meet.example, choose an ordinary space and choose Add rule. For another app, choose Find browsers in the destination menu. When discovery finishes, reopen the menu and select the signed app. Review the signer and full-link notice before adding the rule. Discovery alone never selects an app or sends a link. Remove a row to stop routing. An unmatched address opens in a full tab in the receiving ordinary space. A missing chosen space or changed application blocks the open. An incoming authorization request keeps its one-use callback in the newly opened tab after a matching ordinary space rule and verified switch. The initiating authority, endpoint, state and expiry must still agree. This applies to incoming links only. Ordinary clicks, typed destinations and private pages cannot send links through these rules.

The destination menu exposes each choice as a named accessibility action. Discovery still requires the Find browsers action.

### Handoff

A rule can name a space that the receiving window doesn’t show. Without a call, the window changes to that space. During a call it stays, because changing spaces would end the call. On the Mac, ``SpaceDirectory`` hands the link to another window of that space and brings it to the front, or opens one. At most 16 links wait for a space, only in memory. On iPhone and iPad an alert offers to end the call and open the link, or to ignore it.

A link waits while a question, the private lock or Close All needs an answer. It closes an open sheet, like a Home Screen action. A link never opens in private tabs. Without a rule it goes to the space underneath them.

Release declares the system browsing activity. When macOS sends a webpage to Plume, the receiving ordinary window checks the URL and applies its usual incoming link rules. Only the web address is used. The activity cannot supply a local file or complete a sign-in request. Plume does not advertise open pages to other devices.

### Boundaries

``LinkRule`` accepts an ASCII domain with no port, wildcard or internationalized label. Case folds to lowercase. Subdomains and explicit ports are separate authorities and never inherit rules. The command uses the checked address after HTTPS upgrade and tracking cleanup. A chosen app gets that entire link, including any remaining query and fragment. Choose only apps you trust.

### Storage and dispatch

``LinkRulesModel`` holds at most 128 rules. Release seals the local preference with the verified database key. Rules stay outside transferable backups. Optional <doc:SyncFlow> shares ordinary space targets. Routing to other apps stays local. Debug uses a disposable list and never sends a URL to another app.

Rules that this device can’t open never count as an empty list. Links then open in the current space, and sync waits. Remove unreadable rules asks first and starts an empty list. It also forgets the last sync, so the next one brings back what iCloud has instead of deleting it there.

``LinkApplications`` asks macOS for HTTPS handlers only on demand using a reserved example address. It checks eligible signed apps directly in Applications, and Safari on its system volume, off the main actor, shows the signer alongside the choice and rechecks the identity before handoff. The check describes the file at that instant. It cannot guarantee against a concurrent replacement. See <doc:Security>.
