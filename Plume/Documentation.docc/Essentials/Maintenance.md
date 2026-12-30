# Maintain Plume

Use the same local commands to fix a bug or add a feature from any trusted checkout.

## Overview

Start with `AGENTS.md` and `AgentTools/README.md` in the repository root. Describe the expected behavior and provide a reproduction. `AgentTools/plume status` shows the SDK, Git state, hook status and most recent local task. Confirm whether the task still applies. One checkout has one active task.

### Choose the smallest useful change

Identify the owning flow using <doc:FolderStructure>. Read <doc:Choices>, <doc:Architecture> and <doc:Code>. Use <doc:Testing#Platform-coverage> to decide where to reproduce the issue and verify the change. Check <doc:AppStore> for differences between the two Mac builds and the touch devices. Preserve everything outside the requested scope. Start the task with `AgentTools/plume start name`. The person or agent doing the work reviews the full staged diff.

Try Xcode MCP first. Open the workspace, then search the relevant documentation. Read Apple's current Markdown and the installed Xcode skills using the shared commands. When MCP is missing, document the gap and check current sources and the selected SDK directly. Choose current native APIs and keep working paths for macOS 26, iOS 27 and iPadOS 27 where applicable. Revisit the decision if the SDK changes.

### Share commands and settings

Before changing a command or preference, compare the Mac menu bar, the iPad menu bar in both layouts, the touch controls on iPhone, iPhone Duo and iPad, and each platform’s Settings. Look up the supported interaction and reserved shortcuts in Apple’s current documentation. Keep the label, shortcut, default, enabled state and result consistent wherever the same action is available.

Share SwiftUI menu definitions and the underlying model. Route each control to the same action in the focused window, respecting the current space, private lock and any pending decision. Keep platform-specific presentation separate when the system provides different controls. For example, Mac and iPad share the rule that decides whether Command-W closes a tab or a window. Each system closes its own window.

Check every applicable entry point, including a hardware keyboard, narrow iPad windows and switching between windows. Document intentional differences in the owning flow and record coverage or exclusions in the review. See <doc:SettingsFlow#Shortcuts> and <doc:TouchInterface#The-iPad-menu-bar>.

### Read Apple documentation as Markdown

Append `.md` to the path of an Apple documentation page. For example, [SwiftUI in Markdown](https://developer.apple.com/documentation/swiftui.md) exposes a framework index with links to individual symbols. Use the Markdown to supplement Xcode MCP results or investigate APIs missing from its search index. Run `AgentTools/plume apple swiftui` or pass the full Apple URL with or without the suffix. Use `AgentTools/plume apple swiftui --links` to locate the Focus collection. Follow it with `AgentTools/plume apple /documentation/SwiftUI/Focus`. From that collection, open `AgentTools/plume apple 'SwiftUI/View/defaultFocus(_:_:priority:)'`. Keep the argument labels and parentheses intact.

Read each relevant page through its discussion and related links. Check the symbol's availability on each affected system in the opening metadata and verify it against the installed SDK. The framework index alone cannot establish availability. See `AgentTools/AppleDocs.md` for link formats, design guidance and fallback steps.

### Measure and verify

Profile the affected interaction with Instruments before and after every runtime change. Compare on the same machine using the same offline fixture and settings. See <doc:Performance> for budgets. Use focused tests and extend them to other affected flows and threat boundaries. The tools reject missing test selections, failed runs and stale evidence. <doc:Testing> covers scope and <doc:Security> sets the minimum protections.

For visible changes, compare screenshots against the starting app, <doc:Look> and the applicable guidance in <doc:MacApp> or <doc:TouchInterface>. Check small windows, text expansion, keyboard focus, VoiceOver and accessibility settings. Keep real screenshots private. Explain the evidence and any remaining gaps. For work that cannot change the browser's runtime, time the relevant checks instead.

### Hand off safely

Stage only intended changes. `AgentTools/plume check` builds from the index in a temporary directory. Follow <doc:Documenting> when updating this catalog. Record decisions and numbers in the private task folder and update public documentation with durable behavior. Never add a local path, account or real browsing capture to a commit.

Review the staged content using <doc:Repository>. Run `AgentTools/plume finish` and `AgentTools/plume verify` before committing. In a trusted clone, `AgentTools/plume install` enables local Git hooks after inspection. Checks cannot replace review or force a new machine to trust scripts. Only the repository owner may push or authorize distribution.
