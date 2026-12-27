# The App Store Version

One target for iPhone, iPad and Mac, what it leaves out and how the code stays apart.

## Overview

Plume comes in two versions from one code base. The direct download for the Mac keeps every feature. The `Plume App Store` target builds one app for iPhone, iPad and Mac with only what App Review allows. Both use the same bundle identifier, so one App Store record covers every system. Each release needs one upload for iOS and one for macOS. The version is `MARKETING_VERSION` in `Plume.xcconfig`, always with three numbers. Only the direct download adds a fourth one, for Chromium updates. See <doc:Repository#Versions>.

The iPhone and iPad app needs iOS 27. The parts for an open iPhone Duo need iOS 27.1 and are guarded with availability checks. The Mac app needs macOS 26, like the direct one. <doc:TouchInterface> describes the iPhone and iPad interface.

### What it leaves out

The app never mentions a missing feature. [App Review guideline 2.5.19](https://developer.apple.com/app-store/review/guidelines/#software-requirements) also refuses hidden or dormant ones, so their code isn't in the app at all.

| Left out | iPhone and iPad | Mac | Why |
|---|---|---|---|
| Chromium and its extensions | Yes | Yes | Guidelines 2.5.2 and 2.5.6: WebKit only, no downloaded code |
| Plume's own updater | Yes | Yes | Guideline 2.4.5: the App Store updates the app |
| Private WebKit switches, such as adapting pages to Dark Mode | Yes | Yes | Guideline 2.5.1: public interfaces only |
| Extra tracking and fingerprint protection | Yes | Yes | Only a private switch turns them on. WebKit’s own protections and Global Privacy Control stay on |
| Local assistants | Yes | Yes | Held for a later version |
| Proxies and the kill switch | Yes | Yes | Without a private switch, WebRTC could show the real address |
| Chromium's threat lists and Secure DNS | Yes | Yes | Only Chromium pages use them. WebKit keeps its fraud warning |
| Safari web extensions | Yes | No | They come from installed Mac apps |
| Plume's saved logins and passkeys | Yes | No | iPhone and iPad fill in Apple's own |
| Work accounts, client certificates and sign-ins that end on this device | Yes | No | They depend on the Mac |

Some features work differently instead:

- Search suggestions ask once, the first time the person types. [Guideline 5.1.2](https://developer.apple.com/app-store/review/guidelines/#data-use-and-sharing) asks for permission before what someone types goes to another company.
- iPhone and iPad save downloads in Plume's own folder in Files.
- iPhone and iPad give websites no notifications. Service workers, which some sites use to work offline, stay off until Apple grants the default browser entitlement.
- JavaScript in a local HTML file runs in Lockdown Mode after the person allows it, without WebGL, WebAssembly or calls. The rules permit it: Plume only shows a document the person opened, with WebKit's own JavaScript (guideline 2.5.6). It adds nothing to the app (2.5.2) and offers no mini apps (4.7).
- A link to another app names the kind of link, because iOS doesn't tell which app would open.
- Finding text on a page uses the system's own bar.
- If the direct version saved proxy rules, the store version for the Mac asks before it browses without them. `SavedRulesQuestion` does this.

### Only the needed code

A runtime check would leave unused code in the app, so each target compiles only its own.

| Condition | Means |
|---|---|
| `#if !PLUME_STORE` | The direct Mac app only |
| `#if os(macOS)` | Both Mac versions |
| `#if PLUME_STORE` | A stand-in for something the store version doesn't have |
| `#if os(iOS)` | iPhone and iPad only |

Prefer a whole file over a condition. `EXCLUDED_SOURCE_FILE_NAMES` in `PlumeStore.xcconfig` names the files the store target leaves out, in groups with the reason. `Plume.xcconfig` leaves the `Touch` folders and the privacy manifest out of the direct app. A new file in `Touch` can't share its name with an excluded Mac file, because the lists match by name.

`AgentTools/store.py` checks the result. It builds both store apps in Release without signing, stops on any warning, and then reads the finished programs. It fails if it finds Chromium, the updater, the assistant, proxies, a private switch from `PrivateWebKit.swift`, a private framework or an embedded one. It also checks the privacy manifest and the protection of the picture helper. `AgentTools/plume check` runs it for every runtime change.

### Size

The store target is built for size with `-Osize`. Measured on 26 December 2026 with Xcode 27.3, the iPhone program is 5.2 MB instead of 6.1 MB. In 12 cold starts each in the simulator the page appeared after 0.56 s either way. Link-time optimization saved nothing more.

### Before a release

These steps need the owner's account and are never automated:

1. Request the [default browser entitlement](https://developer.apple.com/documentation/xcode/preparing-your-app-to-be-the-default-browser) for iOS. iOS doesn’t list Plume as a browser before that. Then add `com.apple.developer.web-browser` to `PlumeMobile.entitlements` and `PlumeCloudMobile.entitlements`, and `PLUME_WEB_BROWSER` to both lines of compilation conditions in `PlumeStore.xcconfig`.
2. Deploy the CloudKit schema to production. Sync starts on, and without the schema every synchronization fails. See <doc:SyncFlow>.
3. Publish the website and check that the four addresses of ``WebsitePage`` open. Settings already links to them. Enter the privacy policy and support addresses in the App Store listing too. See <doc:SettingsFlow>.
4. Check calls, video, website icons, passkeys and VoiceOver on a real iPhone. The simulator can't show them truthfully.
