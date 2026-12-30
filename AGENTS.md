# Plume maintenance instructions

Plume is a personal browser for Mac, iPhone, iPhone Duo and iPad. The direct download and Mac App Store builds run on Apple silicon with macOS 26+. The same App Store target also supports iOS and iPadOS 27+, with open iPhone Duo features guarded for iOS 27.1+. Keep it small, fast, private and unmistakably native. Explain changes in plain language. Work on the requested fix or feature. No numbered plan, earlier private folder, particular assistant or prior chat is required. A new change gets its own private task folder in step 3.

## Start here

1. Read this file, [the shared workflow](AgentTools/README.md) and the relevant articles below. Run `AgentTools/plume status`, `git diff` and `git diff --cached`. Preserve other work, including untracked files. Read the last task's private notes when resuming it. A question or a read-only review needs no setup, task folder, build or evidence, and changes nothing.
2. In a trusted clone, inspect the scripts and enable the repository's local commit checks once with `AgentTools/plume install`. Never replace other hooks without permission. Use the same terminal commands in any agent. Never skip checks with Git flags or fabricate evidence.
3. Name the owning flow, reproduction or acceptance criteria, risks and affected tests. Run `AgentTools/plume start short-task-name` for new work. Use the private task folder it prints for notes and captures. Resume an existing task instead of overwriting its evidence.
4. Check current sources before editing. For any possible runtime change, record `AgentTools/plume profile before` with a representative offline workload. Add a failing regression test for a bug when feasible. Keep changes focused and avoid unrelated rewrites.

## Check every applicable platform

For every feature, fix or update, decide before editing which [destinations](Plume/Documentation.docc/Essentials/Testing.md#platform-coverage) it affects. Consider both Mac builds separately, iPhone, iPhone Duo closed and open, and iPad. Trace shared models, settings, storage, sync, resources and build settings through their callers. Assume shared behavior applies everywhere until the target configuration or feature scope shows otherwise.

Keep [commands and settings consistent](Plume/Documentation.docc/Essentials/Maintenance.md#share-commands-and-settings) across platforms. When adding or changing a menu, toolbar action, keyboard shortcut or preference, match its behavior on Mac and iPad in both layouts, and on iPhone and iPhone Duo wherever it applies. Reuse SwiftUI commands, settings and action logic. Document any platform differences and why they are needed.

Run the relevant checks on each affected destination. `AgentTools/plume check` builds and inspects unsigned App Store releases for runtime changes. Run App Store behavior tests separately with the `Plume App Store` scheme. Record results, justified exclusions and blocked checks in `review.json` under `tests` and summarize them at handoff. A missing device is a blocker for a required check. For documentation alone, verify platform claims against the project and time the documentation checks.

## Four requirements for every change

- **Lightweight by measurement.** Choose a budget from `Performance.md`. Profile both revisions with Instruments using the same Mac, SDK, workload, duration and template. Examine the trace, count and compare the relevant work, and report units and run count. Check main-thread time, memory, wakeups, frames and binary growth as relevant. Investigate regressions and repeat noisy runs. Fix a missed budget or obtain the owner's decision. No recurring timer, extra web process or new dependency for convenience. For docs, tests or tools alone, time the checks and explain why the app is unaffected.
- **Native craft.** Follow `Look.md`, the applicable `MacApp.md` or `TouchInterface.md` guidance and current Apple HIG. Compare real before and after screenshots against the running app and design tokens. Check both appearances, small windows, long localized text, keyboard, VoiceOver, contrast, Reduce Motion and Reduce Transparency. Cover loading, empty, offline, error and denied states. Run an accessibility audit. Explain any untested state. Show substantial visual choices to the owner. Preserve unrelated approved UI.
- **Security.** Treat pages, files, extensions, sync records and external links as untrusted. Define the trust boundary and test denied, malformed, stale and cross-space cases. Preserve sandbox, hardening, isolation and consent. Never log page data, credentials or browsing activity. No telemetry. Use only offline fixtures for testing. Never use the owner's browsing profile or enterprise team. Keep local signing in ignored `Local.xcconfig`. No account changes, uploads or new permissions without explicit authorization.
- **Current Apple APIs.** Try Xcode MCP first, opening the project with `XcodeOpenWorkspace` before `DocumentationSearch`. Also read current Apple Markdown with `AgentTools/plume apple <topic>`, inspect the installed SDK and use `AgentTools/plume skills` to read relevant Xcode skills and references. If a search says the agent isn’t approved, note that opening a project already open in Xcode never asks the owner. Copy the repository to a temporary folder, open that copy’s project with `XcodeOpenWorkspace`, ask the owner to approve the request in Xcode and search again on the same connection. Later connections then work without it. Close the copy with `XcodeCloseWorkspace`. Only a search that answers proves approval. If MCP is still unavailable, record why and use the terminal sources. Recheck on a new session or SDK. Prefer the newest stable API compatible with each affected deployment target. Guard newer APIs with availability checks and a tested fallback. Avoid deprecated or soft-deprecated calls. The SDK and compiler decide availability. Correct outdated guidance when you find it.

**Apple Markdown shortcut.** Append `.md` to the Apple documentation page path, for example [SwiftUI in Markdown](https://developer.apple.com/documentation/swiftui.md). Use it to supplement Xcode search and find details the index misses. Follow relevant links and read the full page. Use `AgentTools/plume apple swiftui --links` to find topics, then open the relevant pages without `--links`. Follow the [worked example](AgentTools/AppleDocs.md) for nested articles, overloads, design guidance and SDK availability.

For encryption, read the inventory in `Security.md` and current CryptoKit guidance. Use authenticated AES-256-GCM with random keys for local data. Prefer supported post-quantum or hybrid key establishment with authenticated recipients where Plume controls public-key encryption. Never invent a scheme or silently downgrade. Record key ownership, unsupported paths, migration and tests. Fail closed where post-quantum protection is required. Never claim a negotiated algorithm without evidence.

## Where to read and write

The catalog is [Plume/Documentation.docc](Plume/Documentation.docc/Plume.md). Read the matching `Flows/<Flow>Flow.md` and these `Essentials/` articles.

| Scope | Articles |
|---|---|
| First change in a session | Choices, Architecture, FolderStructure, Code, Maintenance, AppStore |
| User interaction | Look, MacApp for Mac, TouchInterface for iPhone and iPad |
| Data or external input | Security, xcode-security-settings |
| Runtime behavior | Performance |
| Code and documentation | Documenting, Testing |
| Fixtures, screenshots and commits | Repository |

- Keep feature code in `Plume/<Flow>/Models/` and `Views/`. Use `Models/Data`, `Models/Services`, `Models/Fakes` and `Views/Sub Views` as documented. One view per file. Flows communicate through `App`. Share through `General Views` or `Utilities` only after a second flow needs it. Ask before adding a flow, changing the layout or bringing in packages.
- Swift 6 with warnings as errors. Respect actor isolation. Use `nonisolated` only for work genuinely safe outside the main actor. SwiftUI first. Use UIKit on iPhone and iPad only where the system offers nothing else, for the purposes in [Architecture](Plume/Documentation.docc/Essentials/Architecture.md#UIKit-on-iPhone-and-iPad). Each such file states its `plume-allow` reason above the first UIKit type, even when the type arrives through SwiftUI or WebKit. Ask before adding a purpose. Keep AppKit bridges small and documented for native behavior, accessibility or measured performance. Revisit with each major SDK.
- Only `Plume/Utilities/Engine/` uses WebKit. Keep browser controls native. Put private switches only in `PrivateWebKit.swift` with capability checks and safe fallbacks. Review every `// plume-allow: <reason>` exception.
- Put every preference in the central native Settings interface (⌘, on Mac) on each supported platform. Reuse its model and point shortcuts to the same setting. Bind per-site actions to the verified page. Keep provider dashboards isolated.
- Use Swift Testing in `PlumeTests/<Flow>/` and `PlumeUITests/<Flow>UITests.swift`. Use `PlumeUITests/Touch/` for iPhone and iPad. Add XCUIAutomation for UI. Reserve XCTest for performance metrics requiring `measure`. Never weaken or skip tests to get a pass.
- Document non-private declarations with `///` per `Documenting.md`. Include parameters, results, failure modes and side effects as appropriate. Update all affected DocC articles, links and string catalogs. Add a plain changelog entry for user-visible changes.

## Finish one change

Debug and Release must build with zero warnings across all affected targets. Check the full build logs, including scripts, libraries, linking, embedding, signing and DocC. Fix the cause of each warning. Never hide warnings to pass a check. The only exception is the one diagnostic for the untouched CEF wrapper in [Code](Plume/Documentation.docc/Essentials/Code.md#Chromium-dependency). It never covers Plume’s own code, and every CEF update reviews it.

1. Review and stage only intended paths. No automatic staging, resetting, cleaning, or bundling unrelated work. The tools build a private copy of the Git index. Run `AgentTools/plume profile after` with the baseline options for runtime changes. A test duration alone is insufficient.
2. Warn before UI automation uses the keyboard and pointer. Run `AgentTools/plume check` with relevant `--unit` and `--ui` selections. Widen coverage for shared code, security, uncertain impact and prior failures. Follow `Testing.md`. Any capable agent may review the exact diff. No calendar-based full runs or mandatory second agent.
3. Read `git diff --cached` as a public change, including binary provenance. Complete the private `review.json` with actual evidence, limitations and decisions. Run `AgentTools/plume finish` and `AgentTools/plume verify`. Recheck after changes. Git hooks are a backstop, never a substitute for judgment.
4. Make a separate local commit per completed change unless the owner asks otherwise. Never push. Compiling, running and testing are allowed. Never archive, package, export an app, notarize or distribute unless explicitly requested. Report the result, evidence and remaining risks.

Ask before changing these rules, enforcement or security policy. When a required check is blocked, preserve the work, explain the exact blocker with `NOT FINISHED:` and continue independent checks. Never mark unverified work complete.
