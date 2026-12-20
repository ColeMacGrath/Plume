# Plume

A personal macOS browser with native controls, WebKit by default and Chromium for selected sites or spaces.

WebKit updates with macOS. Chromium needs separate updates to the pinned CEF runtime. Everything around the website is SwiftUI and AppKit.

**This is a personal project.** It is built for one person, in the open. It comes without support, releases or promises, and it isn't on the App Store.

## Work on Plume

Start with [AGENTS.md](AGENTS.md) and the [maintenance commands](AgentTools/README.md). Run `AgentTools/plume status` from the project root. Inspect the scripts and run `AgentTools/plume install` once per trusted clone. The same commands work from a terminal or any coding assistant. If your assistant does not discover instructions, tell it to read `AGENTS.md` first.

## Get around

Press Command-S to show or hide the sidebar. Choose Control-Command-S in Shortcuts if you prefer. Press Command-comma for Settings. General, Spaces, Extensions, Links, Privacy and Shortcuts share one window.

Press Command-T to search or switch tabs. In ordinary browsing, Google suggestions can send multiword searches while you type. Use Settings → General or the switch in the command bar to turn them off. Press Return with no text to open the start page. Press Down from search and use Left, Right and Return to open a pin. Command-1 through Command-8 switch open tabs in sidebar order, skipping closed pins. Command-9 selects the last open tab. Control-Command-9 focuses the tab list.

Release starts on the start page with closed pins. Opening a pin uses its original destination. Sites can remember you across launches in Release. Debug uses separate data. Chromium can write ordinary profiles to disk. Press Command-L to enter a web address or search Google. Plume tries HTTPS first. For eligible failures, it offers a warning before an isolated HTTP visit. Ordinary spaces can remember an exception for the exact site and port. Remove these in Settings → Privacy. Ordinary websites can run JavaScript. Press Option-Command-J for site controls, Shift-Command-J to change the setting, then Command-R to reload.

## What it needs

- A Mac with Apple silicon running macOS 26 or newer
- Xcode 27 or newer. The project uses Xcode's JSON project format.
- For `Lab`, the app for trying things: Apple's Metal Toolchain. Xcode offers it when it's missing, or run `xcodebuild -downloadComponent MetalToolchain`.

## Build it

After configuring local signing below, run `python3 -I PlumeEngine/runtime.py install` and then `python3 -I PlumeEngine/runtime.py check` before building. Installation downloads the pinned CEF and uBlock Origin Lite packages, verifies their contents and signs CEF locally. See [Security](Plume/Documentation.docc/Essentials/Security.md) for provenance and limitations.

1. Create a file called `Local.xcconfig` next to `Plume.xcconfig`. Git ignores it. Put your own team and bundle identifier in it:

   ```
   DEVELOPMENT_TEAM = <your team identifier>
   PLUME_BUNDLE_ID = com.example.Plume
   ```

   Use your own individual signing team. Optional Release iCloud sync needs a provisioned CloudKit container. See [Sync](Plume/Documentation.docc/Flows/SyncFlow.md).

2. Open `Plume.xcodeproj` and run the `Plume` scheme.

Debug builds a separate app, Plume Debug, with its own data. The tests run only there.

## How it works

The documentation is in `Plume/Documentation.docc`. In Xcode, choose **Product > Build Documentation**. It covers the decisions, the architecture,
the security rules and what is measured.

## License

[MIT](LICENSE)
