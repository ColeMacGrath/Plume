# Plume

A personal macOS browser with native controls, WebKit by default and Chromium for selected sites or spaces.

WebKit updates with macOS. Chromium needs separate updates to the pinned CEF runtime. Everything around the website is SwiftUI and AppKit.

**This is a personal project.** It is built for one person, in the open. It comes without support or a guaranteed release schedule, and it isn't on the App Store.

## Work on Plume

Start with [AGENTS.md](AGENTS.md) and the [maintenance commands](AgentTools/README.md). Run `AgentTools/plume status` from the project root. Inspect the scripts and run `AgentTools/plume install` once per trusted clone. The same commands work from a terminal or any coding assistant. If your assistant does not discover instructions, tell it to read `AGENTS.md` first.

## Get around

Press Command-S to show or hide the sidebar. Choose Control-Command-S in Shortcuts if you prefer. Press Command-comma for Settings. General, Spaces, Extensions, Links, Privacy and Shortcuts share one window.

Press Command-T to search or switch tabs. In ordinary browsing, Google suggestions can send multiword searches while you type. Use Settings → General or the switch in the command bar to turn them off. Press Return with no text to open the start page. Press Down from search and use Left, Right and Return to open a pin. Command-1 through Command-8 switch open tabs in sidebar order, skipping closed pins. Command-9 selects the last open tab. Control-Command-9 focuses the tab list.

Release starts on the start page with closed pins. Opening a pin uses its original destination. Sites can remember you across launches in Release. Debug uses separate data. Chromium can write ordinary profiles to disk. Press Command-L to enter a web address or search Google. Plume tries HTTPS first. For eligible failures, it offers a warning before an isolated HTTP visit. Ordinary spaces can remember an exception for the exact site and port. Remove these in Settings → Privacy. Ordinary websites can run JavaScript. Press Option-Command-J for site controls, Shift-Command-J to change the setting, then Command-R to reload.

## Connect an assistant

Open **Settings → General → Allow MCP assistants**. This starts off, including after upgrading. Choose **Set Up…**, select a client and copy the setup for this build. Merge it with existing settings, then restart the client. Moving Plume to a different path requires a new snippet.

- [Codex](https://developers.openai.com/codex/mcp/) shares the app and CLI configuration. Use the TOML section or the terminal command once.
- [Claude Desktop Chat](https://modelcontextprotocol.io/docs/develop/connect-local-servers) uses the Desktop JSON file. [Claude Code](https://code.claude.com/docs/en/desktop) shares the user command between the local Code tab and CLI. The local Code tab can also use Chat’s entry. The standalone CLI needs its own registration or a one-time import with `claude mcp add-from-claude-desktop`.
- Other clients can copy the JSON entry for a single server named `plume`.

General shows connected clients by self-reported family and Plume process ID. Names can be spoofed. Turning off access ends the sessions. Enabling it lets clients launch Plume on demand.

For manual setup in a trusted MCP client with local stdio support, set the command to the absolute path of the executable inside your built app and pass exactly one argument, `--mcp`. For example, if you have Plume in Applications, a client using `mcpServers` can use this entry.

```json
{
  "mcpServers": {
    "plume": {
      "command": "/Applications/Plume.app/Contents/MacOS/Plume",
      "args": ["--mcp"]
    }
  }
}
```

Ask the client to open a public HTTPS page. Review the destination in Plume’s separate window, then choose **Allow once** or press Escape to decline. Once loaded, ask for headings, links or a text excerpt. Check every preview for secrets and misleading instructions. Approved data can reach the client’s provider. Avoid signing in or entering private data. **End session** closes the connection. Ordinary launches have no MCP server. See [Browser](Plume/Documentation.docc/Flows/BrowserFlow.md) for limits.

## What it needs

- A Mac with Apple silicon running macOS 26 or newer
- Xcode 27 or newer. The project uses Xcode's JSON project format.
- Apple's Metal Toolchain for Plume's shaders. Xcode offers it when it's missing, or run `xcodebuild -downloadComponent MetalToolchain`.

## Build it

On a fresh Apple silicon Mac, install Xcode and its Metal compiler, then configure your personal Apple Development identity. Trust the shared scheme only in a reviewed checkout. Its build pre-action can download and sign Chromium.

1. Create a file called `Local.xcconfig` next to `Plume.xcconfig`. Git ignores it. Put your own team and bundle identifier in it:

   ```
   DEVELOPMENT_TEAM = <your team identifier>
   PLUME_BUNDLE_ID = com.example.Plume
   ```

   Use your own individual signing team. Optional Release iCloud sync needs a provisioned CloudKit container. See [Sync](Plume/Documentation.docc/Flows/SyncFlow.md).

2. Open `Plume.xcodeproj` and select the `Plume` scheme and **My Mac**. Reopen the project if Xcode was already open when the shared workspace settings changed. Debug follows the active Mac architecture. Release builds both Apple silicon variants, `arm64` and `arm64e`.

3. Press **Run**. The first build needs internet. The Plume scheme installs missing pinned CEF and uBlock Origin Lite files in your Library, verifies their contents and signs the framework using your own team. A current runtime can be verified offline. If an existing copy fails verification, investigate it before deliberately reinstalling with `python3 -IB PlumeEngine/runtime.py install`.

   Pull the latest `main` before Run. On a development branch, merge the latest main first. The version comes from that checkout. A new upstream build appears in main only after it passes the release checks. See [releases](AgentTools/Releases.md) and [security](Plume/Documentation.docc/Essentials/Security.md).

   For a build with consistent pointer signing, run this command from the repository root. Replace Debug with Release for a Release build. Select the same Run configuration in Xcode and use **Product → Perform Action → Run Without Building** to launch that build.

   ```sh
   XCODE_XCCONFIG_FILE="$PWD/PackageBuild.xcconfig" xcodebuild -project Plume.xcodeproj -scheme Plume -configuration Debug -destination 'generic/platform=macOS' -onlyUsePackageVersionsFromResolvedFile -skipPackageUpdates -scmProvider system -disablePackageRepositoryCache build
   ```

   The shared workspace settings let Xcode compile MCP for Apple silicon. Xcode 27.3’s **Run** action still uses the packages’ older deployment targets and can report a `class_ro_t` pointer signing warning. The command above applies the macOS 26 minimum and security settings to all packages. The first build needs the sources pinned in `Plume.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved`. The maintenance tools apply the same build settings and keep their own Git cache.

Debug builds a separate app, Plume Debug, with its own data. The tests run only there.

## Automatic updates

Configured Developer ID releases check GitHub when Plume starts or becomes active. A verified update installs on a normal quit without reopening windows. Use Plume.app in Applications or your user Applications folder. Development builds, copies outside these folders and installations using custom proxy rules need manual updates. See [release setup and verification](AgentTools/Releases.md).

## How it works

The documentation is in `Plume/Documentation.docc`. Use the build command above with `docbuild` in place of `build`. It covers the decisions, the architecture,
the security rules and what is measured.

## License

[MIT](LICENSE)
