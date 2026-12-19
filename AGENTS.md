# Plume: rules for every agent

Plume is a personal macOS browser: the system's WebKit engine inside a fully native app. macOS 26 or newer.
One person owns it and uses it. Write to them in short, plain words.

`PLAN.md`, `START-HERE.md`, `Steps/`, `Design/`, `tools/` and `.claude/` exist only on the owner's Mac. If they're missing, this is a plain copy from GitHub:
say so, follow these rules and the documentation, and don't recreate them.

## The four rules, on every step

1. **Best practices and top performance.** Measure, don't assume. See `Plume/Documentation.docc/Essentials/Performance.md`.
2. **Best look.** Match `Design/`, then check a real screenshot beside it. See `Plume/Documentation.docc/Essentials/Look.md`.
3. **Security in every part.** Every website is hostile until shown otherwise. See `Plume/Documentation.docc/Essentials/Security.md`.
   **Use post-quantum protection wherever possible for every encryption path.** Check current Apple CryptoKit guidance and deployment availability before changing storage, backups, networking, key exchange or sync.
   Use authenticated AES-256-GCM with random keys for local data. For public-key encryption Plume controls, use supported post-quantum or hybrid key establishment with authenticated recipients. Never silently downgrade or design a custom scheme.
   Record who controls each key exchange, any unsupported path, the reason, tests and migration plan. A feature that requires post-quantum security must fail closed if it cannot provide it. Never claim a negotiated algorithm without evidence.
4. **Current Apple docs, every time.** Training data is older than the SDK. Use all three:
   - the online page as Markdown: `tools/apple-doc webkit/wkwebview`
   - Xcode's MCP server: `XcodeOpenWorkspace` first, then `DocumentationSearch`
   - Xcode's own skills: `tools/xcode-skills`, then read the `SKILL.md` and the references for what you touch

No step is too small for them. A rule that doesn't seem to apply gets a sentence in the step card saying why.

**What wins when sources disagree:** the compiler and the SDK, then Apple's current docs and skills, then `Plume/Documentation.docc`, then this file,
then your memory. Fix the one that lost, in the same step.

## Read before you touch

All in `Plume/Documentation.docc/Essentials/`:

| You touch | Read |
|---|---|
| Anything, the first time in a session | `Choices.md`, `Architecture.md`, `FolderStructure.md`, `Code.md` |
| Anything a person sees or uses | `Look.md`, `MacApp.md` |
| Anything that comes from a website, a file or another app | `Security.md` |
| Anything that runs often, animates, loads or saves | `Performance.md` |
| Any code or any article | `Documenting.md` |
| Tests | `Testing.md` |
| A commit, a fixture, a screenshot, the README | `Repository.md` |

## How every step goes

1. Read `PLAN.md` and pick the first open step. Run `tools/step start <number>`.
2. Open every skill and Apple doc the step names, search Xcode's docs, and open whatever else the work needs.
   Read to the end: `tools/apple-doc` prints long pages in parts.
3. Fill in `Steps/<number>.md`: what each rule means for this step, and what the sources say today.
   Code stays locked until this is done.
4. Build it with its unit tests, and UI tests if it has interface. Keep the step small.
5. Run `tools/step check` for every step. Fix everything it reports. Record scope and results in the card.
   All unit tests run each time, including relevant security tests. Build both Release apps and verify signatures
   for security changes and phase close. Build DocC when documentation or documented declarations change and at phase close.
   The guard treats source edits conservatively and honors stricter step requirements.
6. Tell the owner that UI tests will use the pointer for a moment, then run `tools/step check-ui`. Look at the running app. Save screenshots as `Steps/<number>-<name>.png`, next to the matching picture in `Design/`.
   Run all affected UI suites, including keyboard and accessibility checks. Run the full suite every fourth step
   within a phase and at phase close. Shared UI, security boundaries, build or test infrastructure, uncertain scope,
   missing mappings, pending automation or unresolved failures also require a full run.
   For `[You look]` steps, show the owner and wait. Only after their yes, run `tools/step look-ok`.
7. Fill in `Results` in the step card with real numbers and what you saw.
8. Run `plume-reviewer` only when closing a phase, after the deep checks. Ask only for a review of the whole phase.
   Include the prior commits, current changes and every step card in that phase. Never suggest a verdict.
   Fix findings, then check and review again. A reopened phase needs a fresh review when it closes.
   Keep every step's checks, visual approvals and local commit separate.
9. Run `tools/step finish`. Read the whole staged change as a stranger on the internet would, then commit that step locally. Never push.
10. Tell the owner what changed, what you measured, and which sources you opened.

Open sources again for each step and after a summary, session change, phase change or SDK change.
Use a fresh Xcode workspace opening and documentation search for every step. No cross-step source cache is active.

## When something is in the way

- A source won't open, a tool needs approval, or a decision is the owner's: stop and ask.
  Start that line with `NOT FINISHED:` so it can't be missed. Never skip it quietly, never work around the guard.
- The guard, these rules, `PLAN.md` and `tools/` change only with the owner's yes.
- If the guard is wrong, show the owner its exact message and propose the fix. Don't find a way around it.
- If Apple's docs contradict this folder, Apple's docs win. Say so and propose the correction.

## Where code goes

The owner chose this order. Read `Plume/Documentation.docc/Essentials/FolderStructure.md` before creating any file. The guard refuses files in the wrong place.

```
Plume/<Flow>/Models/             <Flow>Model.swift, Data/, Services/, Fakes/
Plume/<Flow>/Views/              <Flow>View.swift
Plume/<Flow>/Views/Sub Views/    one view per file
Plume/General Views/             views two or more flows use
Plume/Utilities/                 code two or more flows use, and Engine/
Plume/App/                       start-up, windows, and what joins the flows
```

- Name the flow before you write. Each step in `PLAN.md` has a **Where** line.
- Code stays in its flow until a second flow really needs it. Then it moves to a shared folder in the same step.
- Flows never call each other. They go through `App`.
- Put every new browser preference in the single native Settings window (Command-comma). Use a related pane, match Plume’s design and keep shortcuts pointed at the same setting. Route controls through `App` and reuse the owning model. Never create a separate preferences window. Keep site actions bound to the verified page and provider dashboards in their isolated tabs. See `Plume/Documentation.docc/Flows/SettingsFlow.md`.
- A new flow, or another order, needs the owner's yes.

## Tests

Read `Plume/Documentation.docc/Essentials/Testing.md` before writing tests. Each step in `PLAN.md` has a **Tests** line.

- **Unit tests** in `PlumeTests/<Flow>/`: models, services, and every attack in the step's Security line.
- **UI tests** in `PlumeUITests/<Flow>UITests.swift`: what a person does, with the keyboard too, plus Apple's accessibility audit.
- Both use Swift Testing (`@Test`, `#expect`). UI tests add `XCUIAutomation`. XCTest only for `measure`.
- Tests use fakes and saved pages. Never a live website, a real account or the owner's browsing data.
- Never delete, skip or weaken a test to make a check pass. If a test is wrong, say why in the step card.

## Documentation: part of every change, never optional

Code and documentation change together, in the same step. Work whose comments or articles still describe the old behavior isn't finished.
Read `Plume/Documentation.docc/Essentials/Documenting.md` before writing code. It holds what Apple and Swift ask for, with examples.

**In the code**
- `///` on every type, property, method, initializer, enum case and protocol requirement that isn't `private`. `Documenting.md` lists the few exceptions.
- The first line is a summary: one plain sentence fragment, ending with a period, ideally 150 characters or fewer. A method says what it does and returns,
  an initializer what it creates, everything else what it is.
- Then, where they exist: a discussion (why, limits, side effects, cost), `- Parameters:`, `- Returns:` (and when it is `nil`), `- Throws:`.
- Other Plume symbols are named with double backticks, so DocC links them. `//` is only for notes about the implementation.

**In `Plume/Documentation.docc`**
- Before finishing, search the catalog for every symbol and behavior you changed, and update every article that mentions it. Remove what is no longer true.
- Every flow has `Flows/<Flow>Flow.md`. A new flow, shared system or decision gets an article or a section, linked from a group in `Plume.md`.
- An article has a title, a summary of one sentence, `## Overview`, then `###` headers.
- The documentation builds without warnings.

## Finished means

- [ ] It does what the step says, and every state is designed: empty, loading, long, offline, error, denied.
- [ ] `tools/step check` and `tools/step check-ui` are green. The last step of a phase also needs `tools/step check-deep`.
- [ ] Looked at in light and dark, with the keyboard, VoiceOver, Reduce Motion and Reduce Transparency.
- [ ] Performance was measured, and the number is in the step card.
- [ ] Each attack in the step's Security line has a test.
- [ ] Every Apple API was checked today: it exists, isn't deprecated, and works on macOS 26 or has a fallback.
- [ ] Every declaration that isn't `private` is documented, every affected article is updated, and the documentation builds without warnings.
- [ ] Text catalog and changelog match the code.
- [ ] Nothing private is in the change. This repository is public.
- [ ] At phase close, the reviewer passed the entire phase on this exact code.

If one of these can't be met, say which and why. Compiling is the start, not the end.

## Code rules

The full list is in `Code.md`. The ones broken most often:

- Swift 6, warnings are errors, no outside packages without the owner's yes. Never scatter `nonisolated` or similar annotations just to make code compile: fix the real isolation design, and use `nonisolated` only where a type or method genuinely belongs off the main actor.
- **SwiftUI first.** Build controls and screens in SwiftUI. Use AppKit only for required Mac behavior, better accessibility or a measured performance advantage. Keep bridges small, document the reason and revisit them with each major SDK. Never use UIKit.
- `Plume/Utilities/Engine/` is the only place that touches WebKit. Never build browser controls in a web view. Keep the native integrations listed under “SwiftUI first” in `Plume/Documentation.docc/Essentials/Architecture.md`.
- `Plume/Utilities/Engine/PrivateWebKit.swift` is the only place with private switches. Each one checks that it exists and has a safe fallback.
- Never use a deprecated or soft-deprecated API when a replacement exists for macOS 26.
  Newer APIs go behind `if #available`, with a sensible result on macOS 26.
- No telemetry, no analytics, no network calls the owner didn't cause. Never log addresses, titles or page content.
- An exception to a check needs `// plume-allow: <reason>` on that line or the one above. The reviewer judges the reason.
- Document it as you write it. See "Documentation" above.
