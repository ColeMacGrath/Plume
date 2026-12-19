# Maintain Plume

Use the same local commands to fix a bug or add a feature from any trusted checkout.

## Overview

Start with `AGENTS.md` and `AgentTools/README.md` in the repository root. A new conversation can begin with the requested behavior and a reproduction. `AgentTools/plume status` shows the SDK, Git state, hook status and most recent local task. Confirm whether the task still applies. One checkout has one active task.

### Choose the smallest useful change

Identify the owning flow using <doc:FolderStructure>. Read <doc:Choices>, <doc:Architecture> and <doc:Code>. Preserve everything outside the requested scope. Start the task with `AgentTools/plume start name`. A separate assistant or numbered roadmap is optional. The person or agent doing the work reviews the full staged diff.

Try Xcode MCP first. Open the workspace, then search the relevant documentation. Read Apple's current Markdown and the installed Xcode skills using the shared commands. When MCP is missing, document the gap and check current sources and the selected SDK directly. Choose current native APIs and keep a working macOS 26 path. Revisit the decision if the SDK changes.

### Read Apple documentation as Markdown

Append `.md` to the path of an Apple documentation page. For example, [SwiftUI in Markdown](https://developer.apple.com/documentation/swiftui.md) exposes a framework index with links to individual symbols. Use the Markdown to supplement Xcode MCP results or investigate APIs missing from its search index. Run `AgentTools/plume apple swiftui` or pass the full Apple URL with or without the suffix. Use `AgentTools/plume apple swiftui --links` to locate the Focus collection. Follow it with `AgentTools/plume apple /documentation/SwiftUI/Focus`. From that collection, open `AgentTools/plume apple 'SwiftUI/View/defaultFocus(_:_:priority:)'`. Keep the argument labels and parentheses intact.

Read each relevant page through its discussion and related links. Check the symbol's macOS availability in the opening metadata and verify it against the installed SDK. The framework index alone cannot establish availability. See `AgentTools/AppleDocs.md` for link formats, design guidance and fallback steps.

### Measure and verify

Profile the affected interaction with Instruments before and after every runtime change. Compare on the same machine using the same offline fixture and settings. See <doc:Performance> for budgets. Use focused tests and extend them to other affected flows and threat boundaries. The tools reject missing test selections, failed runs and stale evidence. <doc:Testing> covers scope and <doc:Security> sets the minimum protections.

For visible changes, compare screenshots against the starting app, <doc:Look> and <doc:MacApp>. Check small windows, text expansion, keyboard focus, VoiceOver and accessibility settings. Keep real screenshots private. Explain the evidence and any remaining gaps. For work that cannot change the browser's runtime, time the relevant checks instead.

### Hand off safely

Stage only intended changes. `AgentTools/plume check` builds from the index in a temporary directory. Follow <doc:Documenting> when updating this catalog. Record decisions and numbers in the private task folder and update public documentation with durable behavior. Never add a local path, account or real browsing capture to a commit.

Review the staged content using <doc:Repository>. Run `AgentTools/plume finish` and `AgentTools/plume verify` before committing. In a trusted clone, `AgentTools/plume install` enables local Git hooks after inspection. Checks cannot replace review or force a new machine to trust scripts. Only the owner pushes or authorizes distribution.
