# Maintain Plume from any terminal

Read [AGENTS.md](../AGENTS.md) first. This is the shared entry point for any coding assistant or a person. No cloud account, model API, assistant plugin, package manager or private planning files are needed to run the tools. Use Apple silicon, macOS 26+, Xcode 27+ with Instruments, Git and Apple's `/usr/bin/python3`. Configure your own Debug signing as described in the [README](../README.md). Keep secrets out of prompts and version control.

## First use in a trusted clone

Inspect the scripts and hooks before enabling them. From the repository root run

```sh
AgentTools/plume status
AgentTools/plume install
AgentTools/plume status
```

Installation sets `core.hooksPath` locally to `AgentTools/hooks`. Git does not transfer that setting on clone. It refuses an existing hook path or executable hook. Preserve custom hooks and ask the owner to integrate them. The setting applies across worktrees in this Git repository. Only trust reviewed branches because the hook executes code from the current checkout. To undo an installation with no previous setting, verify the current path first and use `git config --local --unset core.hooksPath` with the owner's approval.

## Example for an interface fix

1. Run `AgentTools/plume start search-focus`. Read the affected flow, record the expected behavior, and choose the budget before editing. Task names use lowercase letters, digits and dashes. Use a unique name. `status` shows the active task across chats. Keep one task active per checkout.
2. Try Xcode MCP first. Open the project and search the current documentation. If unavailable, record the limitation and inspect the same declarations in the SDK under `xcrun --sdk macosx --show-sdk-path`. In either case, read the applicable Apple pages and installed skills. For example

```sh
AgentTools/plume skills
AgentTools/plume apple 'swiftui/view/defaultfocus(_:_:priority:)'
AgentTools/plume apple design/human-interface-guidelines/accessibility
AgentTools/plume profile before --fixture start
```

Apple publishes many documentation pages as Markdown. Append `.md` to the page path, for example [SwiftUI](https://developer.apple.com/documentation/swiftui.md). Use this to fill gaps in Xcode search, including related symbols linked from the page. The helper accepts `swiftui`, `https://developer.apple.com/documentation/swiftui` or that same URL with `.md`. See [Follow Apple documentation in Markdown](AppleDocs.md) for a real path through SwiftUI, Focus, a method, a related symbol and the HIG. Use `AgentTools/plume apple swiftui --links` to discover child URLs. Remove query strings and fragments. If the page is missing, check the canonical path in the framework index and the SDK. For runtime work the gate requires a successful fetch and skill export in this task on the current date and Xcode version. It cannot verify that you read them.

For revisions using the MCP Swift SDK, the build helper applies the snapshot’s `PackageBuild.xcconfig` to Xcode’s package projects as well as the app. It requires the shared `Package.resolved`, skips package updates and restricts resolution to the reviewed versions. System Git fetches pinned sources into a private repository cache per worktree and lockfile. Xcode creates fresh working copies for each snapshot. Review new revisions and their manifests before building. Keep package validation enabled. DocC builds the Plume project’s own documentation targets with warnings as errors. The check requires both the Plume and Plume Engine archives. Dependency libraries still compile, but their publishers maintain their API manuals separately. See [Security](../Plume/Documentation.docc/Essentials/Security.md).

3. Reproduce the problem offline, add a test, change the code, update DocC and the changelog, and stage only reviewed paths. `before` builds HEAD. `after` and `check` build the staged tree in temporary directories. Unstaged files are excluded. Only the ignored signing configuration is copied into these directories. New tests must be staged too. Warn before automation takes the keyboard and pointer.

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
- `profile` launches only a dedicated, optimized Debug fixture. Choose `--fixture native|start|sidebar|article|video|sync`, `--seconds 3` through `120` and an installed `--template` such as `'Time Profiler'`, `'Animation Hitches'`, `'App Launch'`, `SwiftUI`, `Allocations` or `Leaks`. Match both runs. Exercise the same action during each recording. Do not type a live address. A start-page trace alone cannot establish a claim about another flow. Use additional targeted Instruments runs when needed. Release-only behavior requires a separate isolated verification and signing approval where applicable.
- For docs or tools alone, stage and run `AgentTools/plume check`. It reports elapsed time, checks privacy and layout, runs the Python tests on tool changes and builds strict DocC for catalog changes. Run `/usr/bin/python3 -IB AgentTools/test_tools.py` for a quick tool-only iteration. No browser trace is needed for non-runtime work.
- `check` never stages, commits, signs into a service, requests provisioning, exports or pushes. Debug builds use Xcode's normal local signing. No test should use an installed browser. The `Plume` scheme exercises the browser. If changing Lab, also build, test and profile Lab itself with its scheme.

## Evidence and handoff

| Field | Record privately |
|---|---|
| change | User goal, owning flow, reproduction and scope |
| apple | Current SDK, Apple topics, skills, MCP findings or fallback and availability |
| security | Boundary, hostile input, denial tests, data lifetime and residual risk |
| performance | Workload, template, runs, before and after numbers with units, target and verdict. For non-runtime changes give check time and reason |
| design | Interaction, captures, accessibility review, user decisions, any gaps or why no interface changed |
| tests | Exact checks, failures, fixes and remaining limitations |
| diff | Review of the actual staged changes, binary origins, privacy and handoff |

Records, traces, captures, build logs and result bundles stay under the checkout's private Git directory in `plume-maintenance/`. They may contain sensitive paths and screenshots. Never attach or commit them. The next agent can run `status` and inspect the task folder. On a new machine the durable context is the code, tests, DocC and Git history. Keep decisions there. Retire old local evidence when no longer needed.

The pre-commit hook checks the receipt, source tree, parent, SDK, local signing fingerprint and review. New input invalidates the result. Repeat affected measurements and checks after editing. If something fails, read the private log and report the blocker. A hook cannot tell whether an agent read the sources, tested the right thing or made a good design decision. The reviewer is responsible for those judgments. No vendor-specific session hook is required.
