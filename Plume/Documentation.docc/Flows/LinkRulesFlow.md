# Link rules

Choose where an exact domain opens when another app sends a link to Plume.

## Overview

Choose Settings → Links or Library → Link rules. Both open the same pane. Enter a domain such as meet.example, choose an ordinary space and choose Add rule. For another app, choose Find browsers in the destination menu. When discovery finishes, reopen the menu and select the signed app. Review the signer and full-link notice before adding the rule. Discovery alone never selects an app or sends a link. Remove a row to stop routing. An unmatched address opens in a full tab in the receiving ordinary space. A missing chosen space or changed application blocks the open. This applies to incoming links only. Ordinary clicks, typed destinations and private pages cannot send links through these rules.

The destination menu exposes each choice as a named accessibility action. Discovery still requires the Find browsers action.

### Boundaries

``LinkRule`` accepts an ASCII domain with no port, wildcard or internationalized label. Case folds to lowercase. Subdomains and explicit ports are separate authorities and never inherit rules. The command uses the checked address after HTTPS upgrade and tracking cleanup. A chosen app gets that entire link, including any remaining query and fragment. Choose only apps you trust.

### Storage and dispatch

``LinkRulesModel`` holds at most 128 rules. Release seals the local preference with the verified database key. Rules stay outside transferable backups. Optional <doc:SyncFlow> shares ordinary space targets. Routing to other apps stays local. Debug uses a disposable list and never sends a URL to another app.

``LinkApplications`` asks macOS for HTTPS handlers only on demand using a reserved example address. It checks eligible signed apps in Applications off the main actor, shows the signer alongside the choice and rechecks the identity before handoff. The check describes the file at that instant. It cannot guarantee against a concurrent replacement. See <doc:Security>.
