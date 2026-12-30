# Code

How Plume's Swift is written.

## Overview

The compiler is the first reviewer, so it runs at its strictest. Everything below comes from Apple's documentation and Xcode skills, or from
swift.org. When they change, they win.

### Compiler settings

These live in `Plume.xcconfig`, beside the project, and `AgentTools/plume check` checks the required protection settings. Settings every target shares go there, not in the project file.

| Setting | Why |
|---|---|
| `SWIFT_VERSION = 6.0` | Data races are errors |
| `SWIFT_APPROACHABLE_CONCURRENCY = YES`, `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` | Simple code stays on the main actor |
| `SWIFT_UPCOMING_FEATURE_MEMBER_IMPORT_VISIBILITY = YES` | A file imports everything it uses, so nothing works by accident |
| `SWIFT_STRICT_MEMORY_SAFETY = YES` | Every unsafe construct must be marked `unsafe`, so it can be found and judged |
| `SWIFT_TREAT_WARNINGS_AS_ERRORS = YES`, `GCC_TREAT_WARNINGS_AS_ERRORS = YES` | Swift and Clang reject compiler warnings |
| `ENABLE_USER_SCRIPT_SANDBOXING = YES` | Build scripts can't touch files they didn't declare |

Build Debug and Release with zero warnings. Check the full log for each affected target. Compiler flags alone miss diagnostics from other steps such as library creation, copying and signing. Keep DocC warning-free too.

`.swift-format` sets the style, checked with the formatter inside Xcode. Use `xcrun swift-format format --configuration .swift-format --in-place` with explicit paths.

### Swift

- Follow Swift's API Design Guidelines: clear where it is used, named for what it means, no abbreviations.
- Prefer `struct` and `enum`. Make impossible states impossible: an `enum` with values instead of several optionals and flags.
- `let` before `var`, `private` before everything else, `final` on every class.
- No force unwraps, `try!` or `as!`. Use `guard`, `if let`, or a typed error. For a fixed address, make one checked helper and test it.
- Give every kind of failure a name. `throws(SomeError)` when the caller handles each case. Never an empty `catch`, never a quiet `try?` on
  a failure that needs to be surfaced to the user.
- Nothing half done: no `TODO`, no commented-out code, no placeholder behavior. Report any remaining work separately.

### Concurrency

- The interface and models live on the main actor. Data that crosses is `nonisolated` and `Sendable`.
- `nonisolated async` runs where its caller runs. Heavy work moves off the main actor with `@concurrent`, or into an `actor`.
- Every task has an owner and is cancelled with it: prefer `.task` and structured concurrency over a loose `Task`. Check for cancellation in loops.
- State can change across an `await`: check again afterwards. For WebKit, check that the tab and address are still the same.
- Never `DispatchQueue`, locks, `Task.detached`, `@unchecked Sendable`, `@preconcurrency` or `nonisolated(unsafe)` to quiet the compiler.
- Wrap old callbacks once, at the edge, with a checked continuation that resumes exactly once. WebKit stops the app if a decision handler isn't
  called: every path must call it.
- Don't scatter `nonisolated` or similar annotations just to quiet the compiler. `nonisolated` is fine where a type or method genuinely belongs off the main actor (such as plain `Sendable` data or pure helpers), not as a shortcut around an isolation bug.

### SwiftUI

Read `swiftui-specialist` with the references for what you write. The points that matter most:

- Views are small `View` structs with only the values they draw. Not computed `some View` properties.
- `@Observable` models, `@State` always private. Never `ObservableObject`.
- `ForEach` uses stable identities, never positions or fresh `UUID()`s. Sorting and filtering happen in the model, not in `body`.
- Change a modifier's value instead of switching between two views, so identity and animation survive.
- `body` has no side effects and does no slow work.
- Every view has a preview with fakes: normal, empty, very long, and error. Previews always stand inside `#if DEBUG`, so they never reach the released app.
- A view that draws nothing by itself, such as a reader, a gesture or one layer of a larger movement, is previewed through the view that uses it. On iPhone and iPad, `TouchPreview` gives a preview its own window with example tabs, and `StageView` shows the parts together.

### Two targets

The App Store target compiles the same files with its own conditions. Leave out a whole file where possible, use `#if` only between complete members, and never inside a list of arguments. A runtime check isn’t enough, because the code would still be in the app. <doc:AppStore> has the conditions and the lists. Build for a real device too. The simulator offers functions that iOS doesn’t have.

### Memory

- A web view, a window or an observer that outlives its purpose is a bug. Closures that live long capture `[weak self]`, or the task is cancelled.
- Test it: close the thing and expect it to be gone.
- Big pictures are decoded at the size they're shown, off the main actor, and cached with a limit.

### Comments and documentation

Part of every change, never optional. <doc:Documenting> has the rules from Apple and Swift. In short:

- `///` on every declaration that isn't `private`, starting with a one-line summary. Then parameters, result and errors where they exist.
- Each flow has its article in `Flows`. Code, comment and article change together.

### Outside code

None by default. Apple's frameworks come first. Before introducing a package, document its purpose, maintenance, license and access, then obtain maintainer approval. Never paste code from elsewhere without its license allowing it and the source named.

### Model Context Protocol

``AssistantProtocol`` implements the tools-only [stdio transport](https://modelcontextprotocol.io/specification/2025-11-25/basic/transports) using Foundation. Keep [initialization](https://modelcontextprotocol.io/specification/2025-11-25/basic/lifecycle) and [per-request versioning](https://modelcontextprotocol.io/specification/2026-07-28/basic/versioning) covered by independent wire fixtures. No SDK or Swift package is needed. See <doc:Security>.

### Chromium dependency

The separate engine uses the BSD-licensed CEF wrapper. Review changes against the pinned archive using `python3 -I PlumeEngine/runtime.py audit`. Keep C++ and Objective-C++ outside the Swift browser. The runtime installer uses the Python standard library and system tools.

On a CEF update, review the wrapper target’s exclusions. The color macro include belongs inside its header. The Windows wrapper and six obsolete API variants compile to empty objects on the macOS target. Leave the vendor tree intact. Only the generated wrapper uses `-Wno-undefined-var-template` because CEF defines its template constants in separate implementation files. Verify that every referenced `kWrapperType` has a definition in the new library. The engine and helpers keep full compiler diagnostics.

Xcode copies the already signed helpers, engine and XPC service intact. Dead code stripping still runs at link time. No target uses App Intents, so restore metadata extraction before adding any.
