# ``Plume_Engine``

Plume's isolated Chromium engine process, started on demand through `PlumeEngine.xpc`.

## Overview

`Plume Engine` runs Chromium Embedded Framework outside Plume's App Sandbox with the Hardened Runtime while its renderer, GPU, and utility helpers run in Chromium's own Seatbelt sandbox. Only Plume, signed by the same developer team with its exact bundle identifier, may connect over XPC.

The engine and its helpers link the Chromium framework at launch. macOS then shares the framework’s fixed-up constant data between processes. Loading it later with `dlopen` cost each process 12 MB. `cef_load_library` still runs, and only looks up functions in the framework already in memory. The `.tbd` files in `PlumeEngineHelper` name the framework’s place in the bundle.

A linked framework runs code before `main`, so a helper’s sandbox has to come first. Every helper links `libPlumeSandbox.dylib` ahead of all other libraries. Its one initializer enters Chromium’s sandbox or ends the process. Chromium’s own helpers work the same way with a library called [Apéritif](https://chromium.googlesource.com/chromium/src/+/refs/tags/156.0.8078.149/content/app/aperitif_mac.cc). Code in this library runs outside the sandbox, so it links only libSystem. The helpers build without Xcode’s debug library, so Debug and Release load in the same order. `ProtectionTests` checks both the order and that limit.

Every request context defaults to fail-closed proxy enforcement until Plume supplies its validated zero-DNS PAC script, WebRTC UDP policy, DNS-over-HTTPS policy, and IO-thread kill-switch state.

A repeated Chromium switch replaces the earlier one. CEF adds its own `disable-features` list before `OnBeforeCommandLineProcessing` runs, so `EngineApp` adds Plume’s list to it. CEF’s list covers features that crash Chromium’s startup. Its `KillOnInvalidNavigationHeaders` entry stays out on purpose: Plume sends no custom headers with a navigation, so Chromium’s check on page requests can stay on. The `/switches` fixture checks the result.

## Priority and drawing

`PlumeEngine.xpc` replaces itself with this app, so launchd still manages the process as an XPC service. It gives a service background priority unless a message is outstanding. Keep the `create` message of every open page and release it in `PageClosed`. An engine without pages returns to background priority.

`visible` follows the selected tab. Hiding a tab also ends its questions and pending downloads. `covered` follows the window and only stops drawing. Apply both through `WasHidden`, so selecting a tab in a covered window doesn’t start drawing.

A page’s own full-screen request sends `fullScreen` to Plume, which owns the window. Leave with `ExitFullscreen(false)`. Passing true makes Chromium wait for a resize that a refused request never produces.

## Request contexts and files

The signed XPC service and CEF browser run outside the app sandbox. The helpers enter Chromium’s own sandbox. Keep JIT limited to Renderer and GPU. Verify the context policy before loading. A successful proxy preference write alone cannot prove DNS or WebRTC routing. Treat protected calls as unavailable pending independent route evidence.

On quit, flush every initialized profile’s cookie store before closing pages and wait at most three seconds for the writes. Plume waits for the process to exit because launchd stops the service with its host. Keep `JoinExistingSession` in the service’s `Info.plist`. Without it Chromium can’t reach its key in the login keychain and skips every cookie write without reporting an error. The profile folder and the key’s name both come from `PLUME_BUNDLE_SUFFIX`. Change them together, since a folder can’t be read with another copy’s key.

Use separate memory contexts for private, temporary and isolated visits. Restrict cookies on private requests and apply the ordinary space preference independently. Set Chromium’s own third-party cookie blocking on each profile and turn off Related Website Sets, then read both preferences back. Chromium compares sites, so a page’s subdomains keep their cookies, and the block also covers cookies that scripts read and write. Until both preferences read back as set, a request filter that compares exact hosts and schemes blocks instead. It is stricter and can sign people out of sites that span subdomains. Host cookie removal leaves other kinds of site data. Confirm a whole-profile reset only after the saved directory is absent.

CEF requires paths. For transfers, resolve the descriptor supplied by Plume and verify it against the filesystem entry. Keep uploads tied to temporary document snapshots and downloads to private staging. Take an extension only as a descriptor to a prepared folder, check its files and identifier, and apply it before Chromium starts. Copy those files on their own queue, so pages keep answering. `approvals` names up to two versions of each extension, each with its digest and its own choice. Apply removals first, keep a removal until every profile is clean, and replace installed files only with files on that list. Shared frames must fit the approved dimensions, stride and total byte limits.

### Sign-in, unsent work and pointers

Chromium asks for HTTP credentials without naming a frame. Accept only a basic or digest challenge whose host and port match the pending main HTTPS navigation, which ends at its `OnLoadStart` or failure. The blank page behind a new tab can start after that challenge, so its `OnLoadStart` must not cancel the question. Never answer from proxy credentials.

`OnBeforeUnloadDialog` sends the `leave` question for a visible page and continues at once otherwise. A pointer image travels as raw pixels of at most 256 by 256. Plume refuses one that is incomplete or larger than 128 points and shows the arrow.

### Shortcuts

A `key` message with an `id` is a shortcut that the page sees before Plume’s menus. `PageClient` keeps the last eight numbers. If Chromium reports in `OnKeyEvent` that the page did nothing with the keys, the engine sends `unusedKey` with the same `id`, and Plume runs its own command. Silence means that the page used them.

### Language and pace

Pages see the Mac’s first language and its base, such as `es-MX,es`, in requests and scripts. The rest of the language list would make the Mac easier to recognize. The engine reads it once at launch.

`create` and `resize` carry the display’s frame rate, from 60 to 120. Plume sends 60 in Low Power Mode, and checks again when the window changes display, changes size or becomes visible.

Chromium lends each frame only during `OnAcceleratedPaint`. `FrameRing` keeps three surfaces and copies the part that changed since each was last written. It copies the whole frame when the size or visibility changes, when Chromium reports no changed part, or when the frame numbers skip. Changes of up to about a million pixels are copied in memory, because waking the GPU and waiting for it costs more. Metal’s view of each of the three surfaces lasts as long as the surface. Chromium’s surface gets a new view every time, because Chromium may replace it. Outside the reported part, Chromium can differ from a full redraw by a few color levels in some edge pixels.

### Assistive apps

`outline` with a `value` of true starts Chromium’s own description of the page, which CEF gives to `CefAccessibilityHandler`. Plume sends it only after an assistive app looks inside the page, and false when the page closes. `PageAccessibility` keeps the needed values, cuts long text and splits each update into JSON messages of at most 400 parts and 4 MB, sent as `change`. A part that no longer fits starts the next message. Only the last one has `end`. CEF leaves out scrolling of the main document, so `OnScrollOffsetChanged` sends it as `x` and `y`. The assistant’s sign-in page sends nothing.

### Security list

`securityList` carries the certificates that Chromium must refuse, as `list`, with a `request` identifier. Plume verifies its signatures, then sends it after `hello` and after an update. The engine writes `SecurityList` beside the profiles and calls `CefLoadCRLSetsFile`, which reads the file later at the lowest priority and reports nothing. The engine then runs the same steps itself, after Chromium’s, and answers with `erased`, the same `request` and `ok`. Chromium holds work of that priority back until its first page has loaded, so the engine sets `StartupDelayVisibleTabTimeout` to zero. Measure the time to the answer again after a CEF update. Replace the file instead of changing it, because a read can still be waiting. Chromium ignores a list with an older sequence number and can’t drop one while it runs. Keep `disable-component-update`, since Chromium registers all of its components without it.

### Printing

`print` with `id`, `url`, `width`, `height` and a directory descriptor asks for a PDF named `Page.pdf`. Paper sizes are in inches. The engine always answers with the same `id` and a `value`. A `print` message from the engine without an `id` is a website’s own request. The renderer helper sends it to the browser process as a message named `print`, and `PageClient` limits how often it passes on.

### Logins

`login` carries a `kind`. The engine sends `found` with the place of a focused sign-in field, `gone`, `typed` with the submitted `name`, `password` and `origin`, and `answer` with the `id` of a request and a `value`. Plume sends `find`, `collect`, `asks` and `fill`, the last with a name, a password and the only origin that may receive them. `PageClient` passes these on only for the visible HTTPS main frame, sends `fill` only while the open document has that origin, and never keeps or logs them. The renderer helper runs the fixed rules in `LoginScript.h`, an exception to its rule against running script in a page. Each text is limited to 1,024 bytes and a longer one is dropped, since a cut password would be saved wrong.

### Certificates

`certificate` carries an `id`, the `site` that asks, `main` when it is the server being opened, and `values`, a JSON list of names and SHA-256 digests in Base64. Plume answers with the `id` and a `position`, or without one to continue with none. `PageClient` never lets Chromium choose or show its own window. It lists at most 20 certificates, holds eight requests, and refuses them when the page hides or closes. Chromium remembers either answer for that server until the engine quits.

### Passkeys

`passkey` from the engine carries a random `id`, the page’s `text`, the `url` of the document that asked, and `clicked`. `PageClient` reads the address from the frame, so the page can’t choose it. Plume answers once with the same `id` and a `text`. `create` turns this on with `passkeys`, which private pages leave off. The renderer helper installs the function in `PasskeyScript.h` from `OnLoadStart`, before the first script of an HTTPS main document. `OnContextCreated` is too early, because Chromium hasn’t added the passkey classes yet. A document can have 32 calls open and each text is limited to 65,536 bytes.

### Location

`location` from the engine means that a main HTTPS document starts or stops needing the Mac’s position. It carries a random `id` for the document, its `url`, `value` for starting, and `precise` when the page asked for high accuracy. Plume answers any number of times with the `id`, the `site` that may receive it and a `kind`: `allowed`, `position`, `unavailable` or `denied`. A position has `latitude`, `longitude`, `accuracy` and `time`, and optional `altitude`, `altitudeAccuracy`, `heading` and `speed`. `PageClient` checks every range and the origin of the open document before it passes one on.

`create` turns this on with `location`, which private and extension pages never have. The renderer helper installs the function in `LocationScript.h` from `OnLoadStart`. It starts a page’s timeout once the person agrees, joins several calls into one request, and reports the state in `navigator.permissions`. The engine has no location entitlement, and `OnShowPermissionPrompt` still refuses Chromium’s own requests, such as those from embedded frames. Chromium’s `<geolocation>` button is off, because it asks without naming its frame. Sites then use the ordinary calls.

### Protected playback

`playback` from the engine means that Chromium refused a document’s request for Widevine, FairPlay or PlayReady. It has no values. The renderer helper replaces `requestMediaKeySystemAccess` from `OnContextCreated` in every web frame that offers it, calls the original and returns its promise. `PageClient` passes on one report per main document. The helper releases the original function in `OnContextReleased`.

### Dragging

`StartDragging` sends the item’s image and what another app may receive: a web address, text and a picture’s own bytes. Plume hands these to macOS only after the pointer leaves the page, then reports the end with `out`. Until then the engine keeps the drag. Pointer messages then become `DragTarget` calls. The page answers each position later through `UpdateDragCursor`, so a drop waits for the last answer, at most half a second. A quick flick can release the button before `StartDragging` arrives. Finish that drag where the pointer stopped.

For something from another app, `enter` carries a count of files, `link` or `plain`, and the engine shows the page stand-ins. `drop` carries the page’s address with a web address, text or descriptors for Plume’s private copies, which `StagedFiles` checks as it does for the picker. `Deliver` fills in the item Chromium already holds and drops it. Don’t leave and enter again with the real contents. A page such as an image search closes its drop area and misses the drop. If a frame has another origin, `spot` first asks the main document’s renderer what is at that point. The question carries the number of frames in the page and inside other frames, so a closed shadow root can’t hide one.

### File questions

`OnFileDialog` names no frame. If every frame shares the page’s origin, the question goes to Plume at once. Otherwise `DecidePicker` waits for the open `spot` questions, then refuses while `EmbeddedSitesAreQuiet` is false. A new frame has no address until its first commit, and CEF’s wrapper ends the engine when asked to parse an empty one. Read addresses through `Parse`, which checks first. Call `NotePress` or `NoteTyping` before sending any new kind of input to Chromium, or an embedded website could ask for files unnoticed. `touched` makes a frame answer after the input queued before it. Clear neither record when a navigation starts, since the old document can still ask.

### Device requests and contextual downloads

Main-frame microphone and camera requests remain separate. One distinct single-device request can wait for the current answer. The main navigation event cancels outstanding decisions even on reload. `OnLoadStart` also cancels them and sends `document`, because a page restored from history can commit without that event. Chromium reports the new address after `OnLoadStart`. A script that changes the address in place never reaches it. Loading a subordinate frame does not cancel a prompt. Recheck the frame and origin before presenting the next request. The isolated Debug audio fixture requires the simulated-device switch before it can ask for a microphone. Screen sharing retains its separate approval.

Disable Blink’s `UserMediaElement` and `CameraAndMicrophoneElements` at startup. The embedded controls reach `OnShowPermissionPrompt` without the initiating frame. Sites can feature-detect the missing controls and use `getUserMedia`, which supplies the frame to `OnRequestMediaAccessPermission`. Check both feature names against the pinned Blink runtime when updating Chromium.

Dismiss secondary device prompts without saving a denial. For an approved microphone, mirror confirmed live capture only in an eligible memory-only request context at the exact HTTPS origin. Track each document separately and restore the prior setting when the last owner stops. A shared permission status never authorizes a new stream.

For persistent spaces, Plume’s own pinned extension contains an isolated preview check and a separate HTTPS main-frame status adapter for the microphone and camera. Only the native handler can authorize capture. An approved microphone or camera request updates that document’s status for that device without saving browser permissions or opening another stream. The status outlives the track, so a site that stops a test stream doesn’t ask again on every click. A site that changes devices can stop the old one after Plume approved the new one and before that one runs. `OnMediaAccessChange` then holds the end of capture until the approved device starts, or for at most five seconds. Keep the bundle digest in sync with reviewed content.

The native context menu sends a checked HTTPS target and source document. Recheck both, the visible main frame, TLS evidence and the proxy guard before starting the GET. The ordinary download handler owns delivery.

For Copy Image the engine keeps the address of the picture under the newest menu, and `copyImage` carries none. One menu allows one copy. The document must still be the one the menu opened on and the proxy guard must allow the address. `DownloadImage` uses the page’s cache, cookies and proxy, and Chromium’s renderer decodes the picture. The engine encodes a PNG away from its main thread, which serves every page, and sends at most 8,192 pixels a side and 128 MB. On an M1 Max a noisy 24-megapixel picture took 1.2 seconds. Reading its pixels held the main thread for 15 milliseconds. Plume puts those bytes on the clipboard without decoding them.
