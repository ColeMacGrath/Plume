# Plume

A personal macOS browser: the system's WebKit engine inside a fully native app.

Plume uses the same engine as Safari, so its security patches arrive with macOS updates. Everything around the website is SwiftUI and AppKit.

**This is a personal project.** It is built for one person, in the open. It comes without support, releases or promises, and it isn't on the App Store.
It currently opens a local article in each window. Browsing live sites is still in development.

## What it needs

- macOS 26 or newer
- Xcode 27 or newer. The project uses Xcode's JSON project format.
- For `Lab`, the app for trying things: Apple's Metal Toolchain. Xcode offers it when it's missing, or run `xcodebuild -downloadComponent MetalToolchain`.

## Build it

1. Create a file called `Local.xcconfig` next to `Plume.xcconfig`. Git ignores it. Put your own team and bundle identifier in it:

   ```
   DEVELOPMENT_TEAM = <your team identifier>
   PLUME_BUNDLE_ID = com.example.Plume
   ```

   A free Apple account is enough.

2. Open `Plume.xcodeproj` and run the `Plume` scheme.

Debug builds a separate app, Plume Debug, with its own data. The tests run only there.

## How it works

The documentation is in `Plume/Documentation.docc`. In Xcode, choose **Product > Build Documentation**. It covers the decisions, the architecture,
the security rules and what is measured.

## License

[MIT](LICENSE)
