# Maintain Plume from any terminal

Read [AGENTS.md](../AGENTS.md) first. This is the shared entry point for any coding assistant or a person. No cloud account, model API, assistant plugin, package manager or private planning files are needed to run the tools. Use Apple silicon, macOS 26+, Xcode 27+ with Instruments, Git and Apple's `/usr/bin/python3`. Configure your own Debug signing as described in the [README](../README.md). Keep secrets out of prompts and version control.

## First use in a trusted clone

Inspect the scripts and hooks before enabling them. From the repository root run

```sh
AgentTools/plume status
AgentTools/plume install
AgentTools/plume status
```

Installation sets `core.hooksPath` locally to `AgentTools/hooks`. Git does not transfer that setting on clone. It refuses an existing hook path or executable hook. Preserve custom hooks and coordinate their integration with the repository owner. The setting applies across worktrees in this Git repository. Only trust reviewed branches because the hook executes code from the current checkout. To undo an installation with no previous setting, verify the current path first and use `git config --local --unset core.hooksPath` with approval from the repository owner.

## Example for an interface fix

1. Run `AgentTools/plume start search-focus`. Read the affected flow, record the expected behavior, and choose the budget before editing. Use the [platform checklist](../Plume/Documentation.docc/Essentials/Testing.md#platform-coverage) to identify affected builds and device layouts. Task names use lowercase letters, digits and dashes. Use a unique name. `status` shows the active task across chats. Keep one task active per checkout.
2. Try Xcode MCP first. Open the project and search the current documentation. If unavailable, record the limitation and inspect the same declarations in the SDK under `xcrun --sdk macosx --show-sdk-path` or `xcrun --sdk iphoneos --show-sdk-path` as applicable. In either case, read the applicable Apple pages and installed skills. For example

```sh
AgentTools/plume skills
AgentTools/plume apple 'swiftui/view/defaultfocus(_:_:priority:)'
AgentTools/plume apple design/human-interface-guidelines/accessibility
AgentTools/plume profile before --fixture start
```

Apple publishes many documentation pages as Markdown. Append `.md` to the page path, for example [SwiftUI](https://developer.apple.com/documentation/swiftui.md). Use this to fill gaps in Xcode search, including related symbols linked from the page. The helper accepts `swiftui`, `https://developer.apple.com/documentation/swiftui` or that same URL with `.md`. See [Follow Apple documentation in Markdown](AppleDocs.md) for a real path through SwiftUI, Focus, a method, a related symbol and the HIG. Use `AgentTools/plume apple swiftui --links` to discover child URLs. Remove query strings and fragments. If the page is missing, check the canonical path in the framework index and the SDK. For runtime work the gate requires a successful fetch and skill export in this task on the current date and Xcode version. It cannot verify that you read them.

The local build helper and CI reject Swift package declarations, the previous package override and a SwiftPM lockfile before building. The MCP implementation uses system frameworks. Verify the separate Chromium runtime as before. DocC must produce both Plume and Plume Engine catalogs with warnings as errors. See [Security](../Plume/Documentation.docc/Essentials/Security.md).

3. Reproduce the problem offline, add a test, change the code, update DocC and the changelog, and stage only reviewed paths. `before` builds HEAD. `after` and `check` build the staged tree in temporary directories. The recorder attaches to the exact process that `profile` starts, so other registered copies of Plume cannot be recorded by mistake. Unstaged files are excluded. Only the ignored signing configuration is copied into these directories. New tests must be staged too. Stage changes to these tools before you use them for evidence. `profile`, `check` and `finish` refuse to run while the tools on disk differ from the staged ones, because the result would come from code nobody reviews. Warn before automation takes the keyboard and pointer.

```sh
git diff --cached
AgentTools/plume profile after --fixture start
AgentTools/plume check --unit StartPageTests --ui 'StartPageUITests/startTyping(appearance:)'
```

4. Read both traces in Instruments. Inspect the local test results and compare both appearances at the same window size. Save the reviewed captures in the task folder as `light.png` and `dark.png`. Use only disposable fixtures. Export attachments privately if needed with `xcrun xcresulttool export attachments --path <result> --output-path <private-directory>`.
5. Complete `review.json` in that folder. Each field requires a concrete statement. Run the following, then make one local commit if authorized.

```sh
git diff --cached --check
git diff --cached
AgentTools/plume finish
AgentTools/plume verify
```

## Choosing checks

- Use `--unit SuiteA SuiteB` and `--ui SuiteC`. Quote method names, including their argument labels, exactly as Xcode reports them. A quoted `'*'` selects a whole target. Keep a full run for genuinely broad impact. A failed, empty, partially selected or skipped run cannot pass.
- App changes need unit coverage. Shared and sensitive paths require wider scope and include `ProtectionTests`. Known view paths need UI coverage. Add UI checks for visible changes in other files too. The classifier is a minimum. Use an extra offline check for a threat or interaction it cannot infer.
- `profile` launches only a dedicated, optimized Debug fixture. Choose `--fixture native|start|sidebar|article|video|sync`, `--seconds 3` through `120` and an installed `--template` such as `'Time Profiler'`, `'Animation Hitches'`, `'App Launch'`, `SwiftUI`, `Allocations` or `Leaks`. Match both runs. Exercise the same action during each recording. One run at a time uses the maintenance app. A second one from any checkout is refused, because both would share its data and engine. Do not type a live address. A start-page trace alone cannot establish a claim about another flow. Use additional targeted Instruments runs when needed. Release-only behavior requires a separate isolated verification and signing approval where applicable.
- For every runtime change `check` also builds the App Store version for iPhone, iPad and Mac without signing, and reads the finished apps. It checks for warnings and specific exclusions including Chromium, the updater, the assistant, proxies or a private switch. Run `/usr/bin/python3 -IB AgentTools/store.py` alone for a quick answer, or add the path of a finished app to inspect only that. See [the App Store version](../Plume/Documentation.docc/Essentials/AppStore.md).
- The `--unit` and `--ui` selections run on the direct Mac app. `--store-unit` and `--store-ui` run the App Store version on a simulator that you already have, named with `--device`, for example `--device 'iPhone Air'`. A change to the touch interface needs them. For the other devices and the App Store version on the Mac, select `Plume App Store` in Xcode and verify that the source matches the reviewed change, because Xcode uses the working tree while `check` uses the index.
- `check` builds Lab when its files or the ones it shares change, and refuses any warning in its logs.
- For docs or tools alone, stage and run `AgentTools/plume check`. It reports elapsed time, checks privacy and layout, runs every Python test suite on tool changes and builds strict DocC for catalog changes. Run `/usr/bin/python3 -IB AgentTools/test_tools.py` for a quick tool-only iteration. No browser trace is needed for non-runtime work.
- `check` never stages, commits, signs into a service, requests provisioning, exports or pushes. Debug builds use Xcode's normal local signing. No test should use an installed browser. For shelf or material changes, keep [the matching offline preview and its checks](../Plume/Documentation.docc/Essentials/Testing.md#offline-design-previews) in sync. Build, test and profile Lab separately when it changes. The `Plume` scheme exercises the browser.

## Evidence and handoff

| Field | Record privately |
|---|---|
| change | User goal, owning flow, reproduction and scope |
| apple | Current SDK, Apple topics, skills, MCP findings or fallback and availability |
| security | Boundary, hostile input, denial tests, data lifetime and residual risk |
| performance | Workload, template, runs, before and after numbers with units, target and verdict. For non-runtime changes give check time and reason |
| design | Interaction, captures, accessibility review, user decisions, any gaps or why no interface changed |
| tests | Results by scheme, OS, device and layout, including failures, fixes, blocked checks and reasons for exclusions |
| diff | Review of the actual staged changes, binary origins, privacy and handoff |

Records, traces, captures, build logs and result bundles stay under the checkout's private Git directory in `plume-maintenance/`. They may contain sensitive paths and screenshots. Never attach or commit them. The next agent can run `status` and inspect the task folder. On a new machine the durable context is the code, tests, DocC and Git history. Keep decisions there.

`finish` and `verify` open the evidence that the receipt names. They check the recordings’ contents and that the test results are the ones that `check` made. If a recording or a result bundle was moved, emptied or replaced, they say `Retained evidence unavailable` instead of passing. Repeat that step then.

Recordings and result bundles are large. Keep those of the change you are working on until its commit exists. After that the numbers in `review.json` are enough, and the owner can delete the `run.trace`, `before-`, `after-` and `checks-` folders of finished tasks. Don’t delete another person’s task.

The pre-commit hook checks the receipt, source tree, parent, SDK, local signing fingerprint and review. New input invalidates the result. Repeat affected measurements and checks after editing. If something fails, read the private log and report the blocker. A hook cannot tell whether an agent read the sources, tested the right thing or made a good design decision. The reviewer is responsible for those judgments. No vendor-specific session hook is required.
