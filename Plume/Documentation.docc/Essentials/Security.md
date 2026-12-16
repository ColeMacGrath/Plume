# Security

What Plume defends, from whom, and how.

## Overview

A browser runs code written by strangers all day. WebKit already isolates each page in its own locked-down process, and Apple patches it.
Plume's job is not to weaken that, and to be careful with everything that crosses from a page into the app.

### Who might attack

1. **A hostile website**, through its address, title, icon, file names, pop-ups, dialogs, downloads and messages to the app.
2. **A bad extension**, with more access than it needs.
3. **A bad file** that was downloaded.
4. **Another app on the Mac** that tries to inject code or read Plume's data.
5. **Us**, by logging browsing data, adding a risky package, or leaving a shortcut in.

### Hardening the app

From Apple's `audit-xcode-security-settings` skill. It is written for C and C++ too. Plume is pure Swift, which already prevents most
memory bugs, so only these apply. `tools/step check` reads the entitlements from the **built Plume Debug**, not just from the project file, and `ProtectionTests`
reads each entitlement and the signed pointers from the running app. From the app's signature on disk it reads the Hardened Runtime and the complete list
of entitlements, and refuses any that isn't expected. Nothing reads the Release app automatically yet, so check it by hand when a protection changes.
<doc:xcode-security-settings> records every decision and what the protections cost.

| Protection | Setting or entitlement |
|---|---|
| Enhanced Security, every target | `ENABLE_ENHANCED_SECURITY = YES` in the project's `.xcconfig` |
| Signed pointers (arm64e) | `ENABLE_POINTER_AUTHENTICATION = YES` (comes with the line above) |
| Runtime protections | `com.apple.security.hardened-process`, `.enhanced-security-version-string` = `2` |
| Hardened heap, read-only system state, library and message limits | `.hardened-heap`, `.dyld-ro`, `.platform-restrictions-string` = `2` |
| App Sandbox | `com.apple.security.app-sandbox` |
| Hardened Runtime | `ENABLE_HARDENED_RUNTIME = YES` |

The two that end in `-string` need macOS 26.4. Their older forms, with the same names without `-string`, cover 26.0 to 26.3.

**Later, not now: hardware memory tagging.** It needs a Mac with an M5 or newer, and the owner's current Mac is older, so it can't be tested.
When the Mac changes: turn on soft mode, read the simulated crash reports, then enforce it.
**Doesn't apply:** checked pointer arithmetic (not for Macs) and the C and C++ warnings, as long as Plume has no C code.

Never add `disable-library-validation`, `allow-unsigned-executable-memory`, `allow-dyld-environment-variables`, JIT or a temporary
sandbox exception. If something seems to need one, that is the owner's decision, with the reason in plain words.

### Rules for what comes from a page

- **Addresses:** open only `https` and `http` (upgraded where possible), plus `about:blank` and `blob:` where WebKit needs them. `file:`,
  `javascript:` and `data:` never open at the top level from a page. Other schemes ask first, naming the app that would open.
- **The address shown is the truth:** it comes from WebKit's committed address, never from the page's title or the address still loading.
  Show the real domain clearly. Show look-alike international names in their encoded form.
- **Text from a page** (titles, dialogs, file names) is data: shortened, without control or direction-changing characters, and never
  shown so that it could pass for Plume's own interface. Dialogs always name the site.
- **Permissions** name the site, are asked once per site, are off for insecure pages and can be seen and removed in one place.
- **Downloads** start only from a person's click or after asking, keep the quarantine flag, can't choose a path, and never open themselves.
  PDFs open in the Mac's app only after the download finishes.
- **Messages from pages to the app** are avoided. The only planned one is for notifications. It runs in its own `WKContentWorld`, accepts
  one small fixed shape, checks the frame's real origin, and is rate limited.
- **Certificate errors** are never bypassed. There is no "continue anyway".
- **Fraud warnings** (`isFraudulentWebsiteWarningEnabled`) stay on.

### Rules for our own code

- The code is public, so assume attackers have read it. See <doc:Repository>.
- Strict memory safety is on. Every `unsafe` needs a reason the reviewer accepts.
- Anything read from disk, iCloud, a link from another app or an old version is checked like a website's data: size, type and range.
- No passwords are stored or handled by Plume. Any other secret goes in the Keychain.
- No address, title or content in logs, crash notes or file names. Use `Logger` with private values.
- No outside packages without the owner's yes.
- Pictures used for the genie and the overview can show private pages. Keep them in the sandbox, skip private windows, and delete them
  with the site's data.
- macOS takes pictures too: AppKit saves one of each window, to restore it at the next launch. A private window turns that off, with
  `restorationBehavior(_:)` in SwiftUI or `isRestorable` in AppKit, and a test proves it.
- A private switch that disappears turns its feature off and tells the owner. It never crashes and never lowers protection silently.
