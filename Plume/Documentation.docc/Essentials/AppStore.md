# The App Store Version

One target for iPhone, iPad and Mac, what it leaves out and how the code stays apart.

## Overview

Plume comes in two versions from one code base. The direct download for the Mac keeps every feature. The `Plume App Store` target builds one app for iPhone, iPad and Mac with only what App Review allows. Both use the same bundle identifier, so one App Store record covers every system. Each release needs one upload for iOS and one for macOS. The version is `MARKETING_VERSION` in `Plume.xcconfig`, always with three numbers. Only the direct download adds a fourth one, for Chromium updates. See <doc:Repository#Versions>.

The app needs iOS 27 on iPhone and iPadOS 27 on iPad. The parts for an open iPhone Duo need iOS 27.1 and are guarded with availability checks. The Mac app needs macOS 26, like the direct one. <doc:TouchInterface> describes the iPhone and iPad interface.

For every change, use <doc:Testing#Platform-coverage> to choose where to run tests. Both Mac builds use the Mac interface. The iPad’s Mac style shares its list, start page and shelf with the Mac, but a finger, a trackpad and the circle that opens a page have their own code. A Mac test cannot cover them.

### What it leaves out

The app never mentions a missing feature. [App Review guideline 2.5.19](https://developer.apple.com/app-store/review/guidelines/#software-requirements) also refuses hidden or dormant ones, so their code isn't in the app at all.

The feather game stays in, together with its two quiet ways in. That is the owner's decision. The same guideline asks that every feature is clear to people and to App Review, so each submission has to describe the game. See <doc:AppStore#Before-a-release> and <doc:GameFlow>.

| Left out | iPhone and iPad | Mac | Why |
|---|---|---|---|
| Chromium and its extensions | Yes | Yes | Guidelines 2.5.2 and 2.5.6: WebKit, and no downloaded code. Apple lets some browsers use another engine with its own entitlement in certain regions. Plume doesn’t ask for it and uses WebKit everywhere |
| Plume's own updater | Yes | Yes | Guideline 2.4.5: the App Store updates the app |
| Private WebKit switches, such as adapting pages to Dark Mode | Yes | Yes | Guideline 2.5.1: public interfaces only |
| Extra tracking and fingerprint protection | Yes | Yes | Only a private switch turns them on. WebKit’s own protections stay on, and Global Privacy Control too from macOS 27 and iOS 27. macOS 26 has no public switch for it |
| Local assistants | Yes | Yes | Held for a later version |
| Proxies and the kill switch | Yes | Yes | Without a private switch, WebRTC could show the real address |
| Chromium's threat lists and Secure DNS | Yes | Yes | Only Chromium pages use them. WebKit keeps its fraud warning |
| Safari web extensions | Yes | No | They come from installed Mac apps |
| Plume's saved logins and passkeys | Yes | No | iPhone and iPad fill in Apple's own. Passkeys work on every site only with the default browser entitlement |
| Work accounts, client certificates and sign-ins that end on this device | Yes | No | They depend on the Mac |

Some features work differently instead:

- Search suggestions ask once, the first time the person types. [Guideline 5.1.2](https://developer.apple.com/app-store/review/guidelines/#data-use-and-sharing) asks for permission before what someone types goes to another company. In the direct download they start on instead, as <doc:Security> explains. The difference is on purpose, so a change to one must keep the other.
- iPhone and iPad save downloads in Plume's own folder in Files.
- iPhone and iPad give websites no notifications. Service workers, which some sites use to work offline, stay off until Apple grants the default browser entitlement.
- JavaScript in a local HTML file runs in Lockdown Mode after the person allows it, without WebGL, WebAssembly or calls. The rules permit it: Plume only shows a document the person opened, with WebKit's own JavaScript (guideline 2.5.6). It adds nothing to the app (2.5.2) and offers no mini apps (4.7).
- A link to another app names the kind of link, because iOS doesn't tell which app would open.
- Finding text on a page uses the system's own bar.
- If the direct version saved proxy rules, the store version for the Mac asks before it browses without them. `SavedRulesQuestion` does this.

### Abilities that Apple approves

Two abilities need Apple's permission. Their code is finished, but signing fails without the permission, so each has a switch in `Plume.xcconfig` that starts off.

| Switch | Entitlement | What it adds |
|---|---|---|
| `PLUME_DEFAULT_BROWSER` | [`com.apple.developer.web-browser`](https://developer.apple.com/documentation/xcode/preparing-your-app-to-be-the-default-browser), iPhone and iPad | The choice of Plume as default browser, Add to Home Screen in the share sheet, service workers and passkeys on every site |
| `PLUME_UNIVERSAL_LINKS` | [`com.apple.developer.associated-domains.applinks.read-write`](https://developer.apple.com/documentation/safariservices/sfuniversallink), Mac | Open in the app that belongs to the website. See <doc:SitePanelFlow> |

After Apple approves one:

1. Turn on the ability for Plume's app identifier in the developer account, so new provisioning profiles include it.
2. Add its line to `Local.xcconfig`, which Git ignores: `PLUME_DEFAULT_BROWSER[config=Release] = YES` or `PLUME_UNIVERSAL_LINKS[config=Release] = YES`.
3. Build again. No code changes. The switch picks the entitlement file and compiles the code.
4. Try it on a real device or Mac. Neither the permission nor what macOS answers can be tested before.

A Release build leaves the code for universal links out while its switch is off. Debug always compiles it with a made-up app for the tests, and asks macOS nothing. The simulator needs no permission, so `PLUME_DEFAULT_BROWSER` is on there. The direct download is built by `AgentTools/ci-build`, which has no `Local.xcconfig`. It needs the setting there and a Developer ID profile with the ability.

`test_tools.py` checks that each pair of entitlement files differs only in the ability.

### Only the needed code

A runtime check would leave unused code in the app, so each target compiles only its own.

| Condition | Means |
|---|---|
| `#if !PLUME_STORE` | The direct Mac app only |
| `#if os(macOS)` | Both Mac versions |
| `#if PLUME_STORE` | A stand-in for something the store version doesn't have |
| `#if os(iOS)` | iPhone and iPad only |

Prefer a whole file over a condition. `EXCLUDED_SOURCE_FILE_NAMES` in `PlumeStore.xcconfig` names the files the store target leaves out, in groups with the reason. `Plume.xcconfig` leaves the `Touch` folders and the privacy manifest out of the direct app. A new file in `Touch` can't share its name with an excluded Mac file, because the lists match by name.

Share a view when both platforms show the same thing, and give it what differs through a protocol or a view builder, like ``TabHost`` and ``StartPageView``. Add a file to the list for iPhone and iPad as soon as nothing there uses it. The compiler keeps unused types with stored names and protocol conformances, so they take space in the app even when nobody can reach them.

`AgentTools/store.py` checks the result. It builds both store apps in Release without signing, stops on any warning, and then reads the finished programs. It fails if it finds Chromium, the updater, the assistant, proxies, a private switch from `PrivateWebKit.swift`, a private framework or an embedded one. It also checks the privacy manifest and the protection of the picture helper. The helper needs a display name too, because App Store Connect refuses an upload without one, and Xcode builds it without a warning. `AgentTools/plume check` runs it for every runtime change.

### Size

The store target is built for size with `-Osize`. Measured on 26 December 2026 with Xcode 27.3, the iPhone program is 5.2 MB instead of 6.1 MB. In 12 cold starts each in the simulator the page appeared after 0.56 s either way. Link-time optimization saved nothing more.

Sharing a view saves code to maintain, not space. When the Mac style on iPad moved to the Mac’s own sidebar and start page, on 31 December 2026, the small iPad versions that it replaced were much shorter than the shared ones:

| Release build | Before | After |
|---|---|---|
| Program on iPhone and iPad, arm64, without symbols | 5.63 MB | 6.15 MB |
| The same, compressed with gzip | 2.49 MB | 2.71 MB |
| Whole Mac app, unsigned | 50.50 MB | 50.04 MB |

Nearly all of the growth is the shelf, the list of tabs, their rows and the hover card, which iPad now runs. iPhone carries it too, because both use one program.

### Before a release

These steps need the owner's account and are never automated:

1. Turn on the abilities that Apple approved, as described above. iOS doesn’t list Plume as a browser before that.
2. Deploy the CloudKit schema to production. Sync starts on, and without the schema every synchronization fails. See <doc:SyncFlow>.
3. Publish the website and check that the four addresses of ``WebsitePage`` open. Settings already links to them. Enter the privacy policy and support addresses in the App Store listing too. See <doc:SettingsFlow>.
4. Check calls, video, website icons, passkeys and VoiceOver on a real iPhone. The simulator can't show them truthfully.
5. Paste the text below into Notes for Review in App Store Connect. [Guideline 2.3.1](https://developer.apple.com/app-store/review/guidelines/#accurate-metadata) refuses general descriptions there. Mention the game on the support page or in the App Store description too, because the notes only reach App Review. This lowers the risk of a refusal but can't rule it out.

> Plume includes a small offline game, "Feather game". It is free, has no ads, purchases, accounts or links, and never uses the network. The waiting game and the best score stay on the device. A game opened from private browsing saves nothing.
>
> To open it: 1. Turn on Airplane Mode, open any website and choose "Play a game" on the page that says you're offline. The button is also on the pages for a website that can't be reached and a page that doesn't exist. 2. Type plume:play in the address field and press Return. 3. On iPhone and iPad, tap Version at the end of Settings five times. On the Mac, click the feather in Settings > General five times.
