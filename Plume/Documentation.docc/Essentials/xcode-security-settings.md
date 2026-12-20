# Security Settings

Every security setting that was considered for Plume, what was decided, and why.

## Overview

This is the decision record that Apple's `audit-xcode-security-settings` skill asks for. <doc:Security> explains the threats. Entries are added or
moved, never deleted. Use <doc:Maintenance> for the shared checks. Inspect the signed variants of Plume Release and Lab separately when their protections change. `ProtectionTests` reads
each entitlement and the signed pointers from the running app, and the complete list and the Hardened Runtime from its signature on disk.

### Swift package builds

The embedded workspace’s shared `WorkspaceSettings.xcsettings` requests signed-pointer variants of Swift packages. Keep both `macOSPackagesShouldBuildARM64e` and `iOSPackagesShouldBuildARM64e`. In Xcode 27.3 the iOS-named key also controls the macOS package architectures. The macOS key alone left MCP without an `arm64e` module. Plume still targets macOS only. Recheck this behavior on Xcode upgrades using <doc:Testing>.

Architecture and deployment target are separate. Xcode 27.3 Run builds some dependencies for macOS 12 and MCP for macOS 15. Linking those objects into Plume can leave Objective-C `class_ro_t` metadata without consistent pointer signing. Use the repository’s documented command for a fully protected build. Verify the link log as well as the architectures and code signature.

Xcode generates separate package projects. The maintenance commands supply `PackageBuild.xcconfig` through `XCODE_XCCONFIG_FILE` so package targets inherit the macOS 26 floor, Enhanced Security and pointer authentication. Keep those three values aligned with `Plume.xcconfig`. DocC generation follows the documentation targets in the Plume project. The check requires both the app and engine catalogs and treats their warnings as errors. Dependency source, validation and library compilation remain intact. The explicit engine architecture stays in its own target. Check both Plume slices and the signed entitlements. The assistant adds no network server entitlement, sandbox exception or new key access group. See <doc:Security> for the lockfile and trust checks.

### Why a pure Swift app turns on Enhanced Security

Swift already prevents most memory mistakes in Plume's own code, so the parts of Enhanced Security made for C and C++ change nothing here and cost
nothing. The other parts protect the whole running app, and that isn't all Swift: AppKit and WebKit load inside it. WebKit's half inside Plume takes
messages from the processes that run strangers' pages, so it is the part an attacker would aim at.

### What it costs

Xcode warns that Enhanced Security can slow an app down, so it was measured, not assumed. Measured three times on 16 December 2026 on an M1 Max with
macOS 27.3: the same empty Release app, 16 launches of each version in alternating blocks, from asking macOS to open it until its window is on screen.

- **Round 1** was before the window had a name for VoiceOver and before the older forms of two entitlements were added. Whether the screen was
  locked wasn't written down.
- **Round 2** has the code as it is now. The screen was locked by the time it ended.
- **Round 3** has the same code, with the screen unlocked from beginning to end. It is the one to compare later steps with.

Launch in milliseconds, the median and the middle half of the runs:

| Version | Round 1 | Round 2 | Round 3 |
|---|---|---|---|
| Everything on | 343 (334 to 356) | 277 (268 to 278) | 278 (266 to 287) |
| Everything off | 318 (311 to 329) | 269 (265 to 276) | 284 (274 to 303) |
| Without signed pointers | 328 (308 to 338) | 275 (269 to 285) | 284 (272 to 302) |
| Without the runtime protections | 346 (327 to 364) | 275 (263 to 289) | 293 (265 to 315) |
| Without guard objects | 344 (322 to 356) | 270 (259 to 280) | 280 (271 to 306) |
| Without the hardened heap | 346 (342 to 354) | 278 (265 to 294) | 282 (271 to 299) |
| Without read-only system state | 351 (337 to 369) | 279 (265 to 282) | 300 (286 to 304) |
| Without platform restrictions | 340 (335 to 357) | 277 (269 to 283) | 292 (286 to 306) |

Memory in megabytes, the median physical footprint just after launch. In rounds 2 and 3 the middle half of the runs spans 0.5 MB at most:

| Version | Round 1 | Round 2 | Round 3 |
|---|---|---|---|
| Everything on | 20.7 | 20.4 | 20.5 |
| Everything off | 19.7 | 19.8 | 19.6 |
| Without signed pointers | 20.7 | 20.7 | 20.5 |
| Without the runtime protections | 19.8 | 19.7 | 19.5 |
| Without guard objects | 19.1 | 19.1 | 18.9 |
| Without the hardened heap | 21.5 | 21.4 | 21.3 |
| Without read-only system state | 20.6 | 20.6 | 20.4 |
| Without platform restrictions | 20.9 | 20.4 | 20.3 |

- **Launch:** everything together cost 25 ms in round 1 and 8 ms in round 2. In round 3 the app with everything on was 6 ms faster than without. In rounds 2
  and 3 the ranges overlap, so no cost can be told apart from the noise. Why every version was slower in round 1 isn't known.
- **Memory:** everything together cost between 0.6 and 1.0 MB. Guard objects took between 1.3 and 1.6 MB, and the hardened heap gave back between 0.8 and 1.0 MB.

An empty app does little work, so this isn't the last word. Apple names guard objects as the ones to watch in an app that uses a lot of memory. The
comparison is repeated when Plume shows pages, lists and animations, and in the final speed step. If one protection then misses a target in
<doc:Performance>, the owner decides with the numbers, and only that one is turned off.

### macOS 26.0 to 26.3

The two entitlements that end in `-string` are the ones Xcode adds today, and Apple lists them from macOS 26.4. Plume supports 26.0, so it also carries
the two older ones with a whole number, which Apple lists from 26.0. Both forms ask for version 2. macOS 27.3 accepts them together. What 26.0 to 26.3 do
with them comes from Apple's pages: no Mac with those versions was there to test it.

### Enabled settings

- `ENABLE_ENHANCED_SECURITY`: in `Plume.xcconfig`, so every present and future target inherits it.
- `ENABLE_POINTER_AUTHENTICATION` enables signed pointers on `arm64e`. The explicit architecture list includes `arm64` and `arm64e`. Debug follows the active Mac architecture to match Swift packages. Release builds both Apple silicon variants.
- `ENABLE_HARDENED_RUNTIME`: no exceptions, so other code can't be injected or loaded.
- `ENABLE_USER_SCRIPT_SANDBOXING`
- `SWIFT_STRICT_MEMORY_SAFETY`: every unsafe construct has to be marked.
- `com.apple.security.app-sandbox`: only the minimum capabilities Plume needs. Each step adds only what it uses.
- `com.apple.security.network.client` in Lab and both Plume builds. WebContent terminated during simulated loads on macOS 27.3 without it. Previously only Lab and Plume Debug loaded pages. Both Plume builds now host WebKit and share `Plume.entitlements` for hardening. Xcode adds the outgoing permission through `ENABLE_OUTGOING_NETWORK_CONNECTIONS`. The target keeps `ENABLE_APP_SANDBOX` on and incoming connections off.
- Both Plume builds enable camera and audio input for calls through `ENABLE_RESOURCE_ACCESS_CAMERA` and `ENABLE_RESOURCE_ACCESS_AUDIO_INPUT`. The generated privacy descriptions explain each use.
- Plume sets `ENABLE_RESOURCE_ACCESS_PRINTING` to `YES` and `ENABLE_USER_SELECTED_FILES` to `readwrite` for printing and user-selected PDF destinations. Both configurations can read and write files the user selects, including files chosen for upload. Plume only reads uploads. No general folder permission is added. Lab stays unchanged. See <doc:BrowserFlow>.
- `ENABLE_RESOURCE_ACCESS_LOCATION` supplies the location entitlement to both Plume builds. `NSLocationUsageDescription` describes the reason. Site grants require macOS 27. The older delegate always refuses. Lab has no device permissions. See <doc:SitePanelFlow>.
- `com.apple.security.hardened-process`
- `com.apple.security.hardened-process.enhanced-security-version-string` to `2`: this also turns on guard objects, which catch the use of freed memory.
- `com.apple.security.hardened-process.enhanced-security-version` to `2`: the older form of the one above. See <doc:xcode-security-settings#macOS-26.0-to-26.3>.
- `com.apple.security.hardened-process.hardened-heap`
- `com.apple.security.hardened-process.dyld-ro`
- `com.apple.security.hardened-process.platform-restrictions-string` to `2`
- `com.apple.security.hardened-process.platform-restrictions` to `2`: the older form of the one above.
- `GCC_WARN_SHADOW`, `CLANG_WARN_EMPTY_BODY`, `ENABLE_SECURITY_COMPILER_WARNINGS`, `CLANG_ENABLE_STACK_ZERO_INIT`,
  `CLANG_CXX_STANDARD_LIBRARY_HARDENING`, `CLANG_ENABLE_C_TYPED_ALLOCATOR_SUPPORT` and `CLANG_ENABLE_CPLUSPLUS_TYPED_ALLOCATOR_SUPPORT`: they come
  with Enhanced Security. They do nothing while Plume has no C code, so nobody has to remember them if that changes.

### Disabled settings

- `ENABLE_HARDWARE_CHECKED_POINTER_ARITHMETIC_SLICE` and
  `com.apple.security.hardened-process.checked-allocations.enforce-checked-pointer-arithmetic-overflow`: Apple offers them for iPhone and Apple
  Watch, not for the Mac.
- The warnings and analyzer checks for C, C++ and Objective-C, such as `GCC_WARN_ABOUT_RETURN_TYPE`, `GCC_WARN_UNINITIALIZED_AUTOS`,
  `CLANG_WARN_IMPLICIT_FALLTHROUGH`, `GCC_WARN_64_TO_32_BIT_CONVERSION`, `CLANG_ANALYZER_SECURITY_INSECUREAPI_STRCPY` and
  `ENABLE_C_BOUNDS_SAFETY`: Plume has no such code. The day it gets any, they are turned on first.
- `ENABLE_CPLUSPLUS_BOUNDS_SAFE_BUFFERS`: the same, for C++. Apple's article says Enhanced Security turns it on. Apple's skill says it doesn't, and Xcode
  27.3 leaves it at `NO`.

### Deferred

- `com.apple.security.hardened-process.checked-allocations`, hardware memory tagging: it needs a Mac with an M5 or newer, and the owner's Mac is
  older, so it can't be tested. When the Mac changes: soft mode first, read the simulated crash reports, then enforce it.
- Signing without `com.apple.security.get-task-allow`: development signing adds it, so a debugger and Instruments can attach to the app. That is right
  while building and measuring. The build for daily use must not have it.

### Security settings during the encryption audit

No new entitlement is needed for authenticated local records, title-count notifications or the compact video window. Local signing, platform restrictions, the app sandbox and outbound access remain unchanged. Xcode's target settings alone cannot verify the installed signature. Check both signed slices and the live process before accepting a release.

### Optional iCloud sync

Only provisioned Release selects PlumeCloud.entitlements. Check the local team, app identifier, exact CloudKit container and service, and the development push entitlement that Xcode adds. Debug and Lab retain their original entitlements. Verify the archive without debugger access before use. Check the exported app’s signed iCloud environment as well. Direct distribution uses Production. A development signature with CloudKit and development push may omit the environment.

### Engine and helpers

The arm64 CEF binary is isolated from the arm64e host. JIT is confined to the renderer and GPU helpers. The engine target has camera and audio-input entitlements for approved sites. Keep library validation, runtime hardening and the CEF renderer sandbox enabled. Check nested signatures on the built application. Xcode skips its embedded-framework layout check for CEF’s flat macOS bundle.

### Release installer

The workflow builds a separate arm64 and arm64e Swift executable with strict memory safety and warnings as errors. Developer ID signing enables the Hardened Runtime. This background helper runs outside the browser sandbox as the current user, with no privileged service or entitlements. It refuses root, follows no caller-specified paths and requires verified app signatures and notarization. Local builds omit the helper and release keys.
