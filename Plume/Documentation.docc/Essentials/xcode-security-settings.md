# Security Settings

Every security setting that was considered for Plume, what was decided, and why.

## Overview

This is the decision record that Apple's `audit-xcode-security-settings` skill asks for. <doc:Security> explains the threats. Entries are added or
moved, never deleted. Use <doc:Maintenance> for the shared checks. Inspect each signed configuration separately when its protections change. `ProtectionTests` reads
each entitlement and the signed pointers from the running app, and the complete list and the Hardened Runtime from its signature on disk.

### Former Swift package builds

This entry is history. No package is part of Plume today, and the build refuses one. Retired the package architecture overrides and the shared package build configuration with the Swift SDK. Those settings previously addressed missing signed-pointer modules and inconsistent `class_ro_t` metadata in older deployment targets. MCP now compiles directly in Plume with macOS 26, Enhanced Security and pointer authentication. No local warning exception remains. Keep both Apple silicon slices, the engine’s explicit architecture, sandbox, Hardened Runtime and signature verification. The assistant adds no listener, entitlement or Keychain access group. See <doc:Testing>.

### Enhanced Security

The Swift app loads system frameworks that handle untrusted web content and messages from other processes. Enhanced Security protects the host process. Review the separate Chromium engine, CEF wrapper and helpers independently because their code, architectures and entitlements differ.

### Measuring overhead

Use the offline launch and steady-state workloads in <doc:Performance>. Compare equivalent builds on the same system with the same foreground state. Record warm launch time, peak and steady physical footprint, and the range of each measurement privately. Keep protections enabled. A budget miss requires investigation and an explicit maintainer decision before any change to a protection.

### macOS 26.0 to 26.3

The `-string` entitlements target macOS 26.4 and later. Plume also includes their integer forms for macOS 26.0 through 26.3. Both request version 2. Verify the signed entitlements and launch behavior on each supported OS range before changing either form.

### Enabled settings

- `ENABLE_ENHANCED_SECURITY`: in `Plume.xcconfig`, so every present and future target inherits it.
- `ENABLE_POINTER_AUTHENTICATION` enables signed pointers on `arm64e`. The explicit architecture list includes `arm64` and `arm64e`. Debug builds only the active Mac’s variant to compile faster. Release builds both, because the pointer-authenticated one protects Macs that support it and the other keeps every Apple silicon Mac working.
- `ENABLE_HARDENED_RUNTIME`: no exceptions, so other code can't be injected or loaded.
- `ENABLE_USER_SCRIPT_SANDBOXING`
- `SWIFT_STRICT_MEMORY_SAFETY`: every unsafe construct has to be marked.
- `com.apple.security.app-sandbox`: only the minimum capabilities Plume needs. Review each new capability against its use.
- `com.apple.security.network.client` permits outbound requests. Both Plume builds host WebKit and share `Plume.entitlements` for hardening. Xcode adds the outgoing permission through `ENABLE_OUTGOING_NETWORK_CONNECTIONS`. The target keeps `ENABLE_APP_SANDBOX` on and incoming connections off.
- Both Plume builds enable camera and audio input for calls through `ENABLE_RESOURCE_ACCESS_CAMERA` and `ENABLE_RESOURCE_ACCESS_AUDIO_INPUT`. The generated privacy descriptions explain each use.
- Plume sets `ENABLE_RESOURCE_ACCESS_PRINTING` to `YES` and `ENABLE_USER_SELECTED_FILES` to `readwrite` for printing and user-selected PDF destinations. Both configurations can read and write files the user selects, including files chosen for upload. Plume only reads uploads. See <doc:BrowserFlow>.
- `ENABLE_FILE_ACCESS_DOWNLOADS_FOLDER` is `readwrite` so verified downloads reach the person's Downloads folder by default. `com.apple.security.files.bookmarks.app-scope` lets Plume remember another folder the person chose in an open panel. No other folder permission is added. See <doc:DownloadsFlow>.
- `ENABLE_RESOURCE_ACCESS_LOCATION` supplies the location entitlement to both Plume builds. `NSLocationUsageDescription` describes the reason. Plume uses it for both engines, and Chromium’s own processes don’t have it. See <doc:SitePanelFlow>.
- `com.apple.security.hardened-process`
- `com.apple.security.hardened-process.enhanced-security-version-string` to `2`: this also turns on guard objects, which catch the use of freed memory.
- `com.apple.security.hardened-process.enhanced-security-version` to `2`: the older form of the one above. See <doc:xcode-security-settings#macOS-26.0-to-26.3>.
- `com.apple.security.hardened-process.hardened-heap`
- `com.apple.security.hardened-process.checked-allocations`: hardware memory tagging, enforced. See <doc:xcode-security-settings#Hardware-memory-tagging>.
- `com.apple.security.hardened-process.dyld-ro`
- `com.apple.security.hardened-process.platform-restrictions-string` to `2`
- `com.apple.security.hardened-process.platform-restrictions` to `2`: the older form of the one above.
- The hardened-process entitlements above are also on `PlumeImageService` and on `PlumeEngineService`, which only starts the engine. The image service has the App Sandbox and no other capability.
- `GCC_WARN_ABOUT_RETURN_TYPE` and `GCC_WARN_UNINITIALIZED_AUTOS` in their strictest form, `GCC_WARN_64_TO_32_BIT_CONVERSION`, `GCC_TREAT_IMPLICIT_FUNCTION_DECLARATIONS_AS_ERRORS`,
  `CLANG_WARN_IMPLICIT_FALLTHROUGH`, `CLANG_WARN_COMPLETION_HANDLER_MISUSE`, `CLANG_TIDY_BUGPRONE_REDUNDANT_BRANCH_CONDITION` and the analyzer checks
  `CLANG_ANALYZER_SECURITY_FLOATLOOPCOUNTER`, `CLANG_ANALYZER_SECURITY_INSECUREAPI_RAND` and `CLANG_ANALYZER_SECURITY_INSECUREAPI_STRCPY`: in `Plume.xcconfig` for every
  target. They cover the engine, its helpers and the services, and any warning stops the build. They cost nothing at run time. These were disabled while the app had only Swift.
- `GCC_WARN_SHADOW`, `CLANG_WARN_EMPTY_BODY`, `ENABLE_SECURITY_COMPILER_WARNINGS`, `CLANG_ENABLE_STACK_ZERO_INIT`,
  `CLANG_CXX_STANDARD_LIBRARY_HARDENING`, `CLANG_ENABLE_C_TYPED_ALLOCATOR_SUPPORT` and `CLANG_ENABLE_CPLUSPLUS_TYPED_ALLOCATOR_SUPPORT`: review these settings per target, including the CEF wrapper and Objective-C++ bridge.

- `Plume App Store` inherits all of the above. iPhone and iPad use `PlumeMobile.entitlements`, or `PlumeCloudMobile.entitlements` with iCloud. They hold the same hardened-process entitlements without the App Sandbox key, which iOS applies to every app. `PlumeImageHelper` has them too, and its extension point requires Enhanced Security.

### Disabled settings

- `ENABLE_HARDWARE_CHECKED_POINTER_ARITHMETIC_SLICE` and
  `com.apple.security.hardened-process.checked-allocations.enforce-checked-pointer-arithmetic-overflow`: Apple offers them for iPhone and Apple
  Watch, not for the Mac. For iPhone it stays open: Apple’s skill ties it to an architecture list made from `ARCHS_STANDARD`, and Plume names its architectures. Flipping the
  switch would prove nothing. It needs a study on a phone with an A19 or later that checks the architectures, the signature and the diagnostics.
- `ENABLE_C_BOUNDS_SAFETY`: only two small C files exist, one that enters the sandbox and one that starts the engine. Neither handles data from a page. The setting needs
  every pointer annotated, so it waits until C code reads untrusted data.
- `ENABLE_CPLUSPLUS_BOUNDS_SAFE_BUFFERS`: off in every target, read from the evaluated settings on 29 December 2026. The reason differs by owner:
  - **CEF wrapper:** its sources come unchanged from the pinned archive and use raw pointers throughout. The setting would only report code that Plume may not edit.
  - **`PlumeEngine` and its helpers:** Plume’s own Objective-C++, compiled against the same CEF headers. Most of it passes CEF’s reference-counted types and Foundation values. Adopting the setting means marking each header boundary and studying every diagnostic, so it needs a change of its own. Until then the strict warnings above, the static analyzer and the limits on each message protect this code.

### What each target gets

Read from Xcode’s evaluated settings. All 17 targets have Enhanced Security, the Hardened Runtime, the security compiler warnings and Swift strict memory safety. C bounds safety, C++ bounds-safe buffers and the pointer arithmetic slice are off everywhere. A static library shows the settings too, but only the program that contains it has a policy at run time.

| Targets | Architectures, signed pointers | Boundary to check in a signed build |
|---|---|---|
| Plume, Plume App Store | arm64 and arm64e, on | Mac sandbox and file access. Cloud and link entitlements by configuration. On iPhone and iPad, the mobile files and the system’s sandbox |
| PlumeImageService | arm64 and arm64e, on | Sandboxed decoder that answers only to the same team and exact identity |
| PlumeImageHelper | arm64 and arm64e, on | The same work on iPhone and iPad, as an extension with Enhanced Security |
| PlumeEngineService | arm64 and arm64e, on | Outside the sandbox on purpose, and only starts the signed engine |
| CEFWrapper, PlumeSandbox, PlumeEngine and its four helpers | arm64, off, because the pinned Chromium has no other variant | A separate process. JIT only in the GPU and renderer helpers |
| Lab | arm64 and arm64e, on | Sandboxed, without network access |
| The four test targets | arm64 and arm64e, on | Never evidence for the released app |

The build setting for the sandbox alone misleads: Lab and the image service have theirs from an entitlement file. Look at the signature.

### Deferred

- Signing without `com.apple.security.get-task-allow`: development signing adds it, so a debugger and Instruments can attach to the app. That is right
  while building and measuring. The build for daily use must not have it.

### Security settings during the encryption audit

No new entitlement is needed for authenticated local records, title-count notifications or the compact video window. Local signing, platform restrictions, the app sandbox and outbound access remain unchanged. Xcode's target settings alone cannot verify the installed signature. Check both signed slices and the live process before accepting a release.

### Hardware memory tagging

Moved here from the deferred list. Every app, `PlumeImageService`, `PlumeImageHelper` and `PlumeEngineService` ask for `com.apple.security.hardened-process.checked-allocations`. The `.soft-mode` entitlement is absent on purpose, so a mismatch ends the process. Apple recommends a period in soft mode first. The maintainer chose enforcement directly, so check it on compatible hardware before relying on it.

- **Where it works:** Mac with an M5 or later, iPhone and iPad with an A19 or later. Other chips ignore the entitlement, and the simulator can’t test it.
- **Chromium:** its browser process and helpers have no hardened-process entitlement, and the system reports none of these protections for them, even though Plume’s service starts them. A tagging fault there is not expected, and tagging doesn’t protect them either.
- **Not used:** `.enable-pure-data` tags plain data too and costs more. `.no-tagged-receive` refuses tagged memory from other processes. Apple describes it for programs that run interpreters or JIT code, and page JavaScript runs in WebKit’s and Chromium’s processes, not in Plume’s.

To check it on compatible hardware:

1. Run `ProtectionTests` on the device. One test asks the system through `os_security_config_get()` whether tagging is active for the running app. An entitlement in the signature isn’t enough. A real M3 with macOS 27.3.1 turns on the hardened heap and read-only platform memory. GitHub’s virtual M1 with macOS 27.0.1 turns on only the heap, measured on 2026-12-29. Whether the chip or the virtual machine decides is unknown, so the test excuses only virtual Macs.
2. In the scheme, choose Run, then Diagnostics, and turn on Hardware Memory Tagging for details while debugging.
3. Browse, watch video, download, switch spaces and open the largest pictures, then look for new crash reports. A tag fault is `EXC_BAD_ACCESS` with code `EXC_ARM_MTE_TAGCHECK_FAIL` (0x106) or `EXC_ARM_MTE_CANONICAL_FAIL` (0x107). Some arrive as `EXC_GUARD`. Keep the reports private.
4. Repeat the workloads in <doc:Performance> with Instruments against a build signed without the entitlement. Compare main-thread time, launch and memory. Apple expects a moderate cost.

Checked on 2026-12-29 on an iPhone Duo with iOS 27.3.1. The system reported tagging as active, and a deliberate read of freed memory ended the app with `EXC_ARM_MTE_TAGCHECK_FAIL` each time. All 657 unit tests passed there without a fault. Nine starts with and nine without the entitlement, in optimized Debug builds:

| Median | With tagging | Without |
|---|---|---|
| Processor time of a start with one page | 302 ms | 292 ms |
| Memory after that start | 24.9 MB | 24.8 MB |
| Reading and writing 20,000 records as JSON | 110 ms | 106 ms |
| 200,000 small allocations | 10.3 ms | 8.3 ms |

No Mac with an M5 has been checked yet.

On a Mac without the hardware, run the same tests with Address Sanitizer, which finds the same kinds of mistake in Plume and its image service. Chromium’s framework stops while loading under it, because it brings its own memory allocator. Use Xcode’s static analyzer for `PlumeEngine` instead. Tests that check a helper’s linked libraries or a time limit fail under Address Sanitizer because of the tool.

### Optional iCloud sync

A provisioned local Release selects PlumeCloud.entitlements. Check the local team, app identifier, exact CloudKit container and service, and the development push entitlement that Xcode adds. Debug uses its own entitlements without iCloud. Verify the archive without debugger access before use. Check the exported app’s signed iCloud environment as well. Direct distribution adds production CloudKit and push entitlements to the browser at final signing. Check the embedded profile and signed claims on each architecture. Helpers and the installer receive no iCloud grants. A development signature with CloudKit and development push may omit the environment.

### Engine and helpers

The arm64 CEF binary is isolated from the arm64e host. JIT is confined to the renderer and GPU helpers. The engine target has camera and audio-input entitlements for approved sites. The engine and its helpers don’t have the hardened-process entitlements, because CEF is prebuilt and its publisher doesn’t state support for them. Keep library validation, runtime hardening and the CEF renderer sandbox enabled. Check nested signatures on the built application. Xcode skips its embedded-framework layout check for CEF’s flat macOS bundle.

### Release installer

The workflow builds a separate arm64 and arm64e Swift executable with strict memory safety and warnings as errors. Developer ID signing enables the Hardened Runtime. This background helper runs outside the browser sandbox as the current user, with no privileged service or entitlements. It refuses root, follows no caller-specified paths and requires verified app signatures and notarization. Local builds omit the helper and release keys.
