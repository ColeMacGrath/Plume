<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Plume/Documentation.docc/Resources/Readme/dawn~dark.svg">
  <img src="Plume/Documentation.docc/Resources/Readme/dawn.svg" width="100%" alt="Plume. Browse in a clear light. A fast, private browser for the Mac. Two engines. Native glass. No telemetry.">
</picture>

<p align="center">
  <br>
  <a href="https://github.com/ColeMacGrath/Plume/releases/latest/download/Plume.zip"><img src="Plume/Documentation.docc/Resources/Readme/download.svg" height="50" alt="Download for Mac"></a>
  &nbsp;
  <a href="#build-it-yourself"><picture><source media="(prefers-color-scheme: dark)" srcset="Plume/Documentation.docc/Resources/Readme/build~dark.svg"><img src="Plume/Documentation.docc/Resources/Readme/build.svg" height="50" alt="Build it yourself"></picture></a>
  <br><br>
  Free and open source. For Macs with Apple silicon and macOS 26 or later.
  <br><br>
  <a href="#everything-around-the-page-is-native">Mac</a>&nbsp;&nbsp;·&nbsp;
  <a href="#pick-the-engine-keep-everything-else">Engines</a>&nbsp;&nbsp;·&nbsp;
  <a href="#measured-not-promised">Speed</a>&nbsp;&nbsp;·&nbsp;
  <a href="#enhanced-security-switched-on">Security</a>&nbsp;&nbsp;·&nbsp;
  <a href="#post-quantum-where-it-counts">Quantum</a>&nbsp;&nbsp;·&nbsp;
  <a href="#let-an-assistant-look-with-you">Assistants</a>&nbsp;&nbsp;·&nbsp;
  <a href="#build-it-yourself">Build</a>
  <br><br>
</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Plume/Documentation.docc/Resources/Readme/morning~dark.svg">
  <img src="Plume/Documentation.docc/Resources/Readme/morning.svg" width="100%" alt="At home on your Mac. A drawing of Plume’s window: a glass sidebar with the address, pinned sites and tabs, beside a web page.">
</picture>

### Everything around the page is native

Plume is SwiftUI and AppKit all the way to the edge of the website. Its own controls are never web pages. One sheet of Liquid Glass holds your address, your pins and your tabs, and it gets out of the way when you want only the page.

<table>
  <tr>
    <td width="50%" valign="top">
      <br><img src="Plume/Documentation.docc/Resources/Readme/symbol-spaces.svg" width="44" alt=""><br>
      <b>Spaces that don’t mix</b><br>
      Work, home, a side project. Each space has its own sign-ins, pins, color and default engine.<br><br>
    </td>
    <td width="50%" valign="top">
      <br><img src="Plume/Documentation.docc/Resources/Readme/symbol-command.svg" width="44" alt=""><br>
      <b>One field for everything</b><br>
      <kbd>⌘</kbd> <kbd>T</kbd> finds a tab, a bookmark or a page you once read. Or it searches the web.<br><br>
    </td>
  </tr>
  <tr>
    <td valign="top">
      <br><img src="Plume/Documentation.docc/Resources/Readme/symbol-split.svg" width="44" alt=""><br>
      <b>Two pages, side by side</b><br>
      Drag a tab, a pin or the address over the page. Let go, and you have split view.<br><br>
    </td>
    <td valign="top">
      <br><img src="Plume/Documentation.docc/Resources/Readme/symbol-sidebar.svg" width="44" alt=""><br>
      <b>A sidebar in three sizes</b><br>
      Full, icons only, or gone. Drag its edge and Plume remembers your choice.<br><br>
    </td>
  </tr>
  <tr>
    <td valign="top">
      <br><img src="Plume/Documentation.docc/Resources/Readme/symbol-calls.svg" width="44" alt=""><br>
      <b>Calls you can see</b><br>
      Each calling tab shows its microphone and camera, and its own button to hang up. In WebKit, stop sharing your screen in the meeting or in macOS.<br><br>
    </td>
    <td valign="top">
      <br><img src="Plume/Documentation.docc/Resources/Readme/symbol-extensions.svg" width="44" alt=""><br>
      <b>Extensions, reviewed first</b><br>
      Plume lists what an extension can reach before it runs. You approve a Safari extension for each space. A Chrome extension works in all your ordinary spaces and keeps separate data in each.<br><br>
    </td>
  </tr>
  <tr>
    <td valign="top">
      <br><img src="Plume/Documentation.docc/Resources/Readme/symbol-proxy.svg" width="44" alt=""><br>
      <b>Proxy rules and a kill switch</b><br>
      Route a site or a whole space. If its proxy is down, the page stays closed instead of leaking.<br><br>
    </td>
    <td valign="top">
      <br><img src="Plume/Documentation.docc/Resources/Readme/symbol-sync.svg" width="44" alt=""><br>
      <b>Sync through your iCloud</b><br>
      Spaces, pins and bookmarks travel encrypted. History, cookies and passwords stay on this Mac.<br><br>
    </td>
  </tr>
</table>

<details>
<summary><b>Find your way with the keyboard</b></summary>
<br>

| Press | To |
|---|---|
| <kbd>⌘</kbd> <kbd>T</kbd> | Search, open an address or switch tabs. <kbd>Return</kbd> with no text opens the start page |
| <kbd>⌘</kbd> <kbd>L</kbd> | Edit the address |
| <kbd>⌘</kbd> <kbd>S</kbd> | Show or hide the sidebar |
| <kbd>⌘</kbd> <kbd>1</kbd> to <kbd>8</kbd> | Go to an open tab in sidebar order. <kbd>⌘</kbd> <kbd>9</kbd> goes to the last one |
| <kbd>⌃</kbd> <kbd>⌘</kbd> <kbd>9</kbd> | Move the keyboard to the list of tabs |
| <kbd>⌥</kbd> <kbd>⌘</kbd> <kbd>J</kbd> | Open the controls for this site |
| <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>J</kbd> | Change JavaScript for this site, then reload with <kbd>⌘</kbd> <kbd>R</kbd> |
| <kbd>⌘</kbd> <kbd>,</kbd> | Open Settings, where you can change the shortcuts |

With Google selected, the command bar asks for suggestions while you type two words or more. Turn that off in **Settings → General** or in the command bar itself. Private windows, the start page and the address field never send text as you type.

</details>

<br>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Plume/Documentation.docc/Resources/Readme/noon~dark.svg">
  <img src="Plume/Documentation.docc/Resources/Readme/noon.svg" width="100%" alt="Two engines. One window. WebKit is the default, updates with macOS and runs Safari extensions. Chromium opens a tab, a site or a space in its own process and runs Chrome extensions. Spaces, logins, passkeys, proxy rules and the kill switch are shared.">
</picture>

### Pick the engine, keep everything else

WebKit opens your pages. When one works better in Chromium, switch that tab, that site or the whole space. Your spaces, saved logins, passkeys and proxy rules work in both.

Chromium starts when a page needs it, or for a few seconds after you choose it for a tab, a site or a space, so that its first page opens sooner. It runs in a separate app behind an XPC service. Plume checks the signature on the other side before it sends anything. Close the last Chromium page and the engine quits half a minute later.

```mermaid
flowchart LR
    plume(["Plume<br/>SwiftUI and AppKit<br/>sandboxed, arm64e"])
    webkit["WebKit<br/>system processes"]
    service["Engine service<br/>only starts the engine"]
    image["Image service<br/>sandboxed, decodes pictures"]
    cef["Chromium<br/>separate app, on demand"]
    page["Renderers<br/>Chromium’s sandbox"]

    plume --> webkit
    plume -- "XPC, same team" --> image
    plume -- "XPC, same team" --> service --> cef --> page

    classDef ocean fill:#4a50f0,stroke:#8fa2ff,color:#fff
    classDef violet fill:#7a35f0,stroke:#d9a6ff,color:#fff
    classDef ember fill:#d8412f,stroke:#ffb08a,color:#fff
    class webkit ocean
    class plume,service,image violet
    class cef,page ember
```

Chromium is also the only outside code in the app. There are no Swift packages. It arrives through [CEF](https://github.com/chromiumembedded/cef), pinned to an exact build and checked against its SHA-256 before it’s signed.

<br>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Plume/Documentation.docc/Resources/Readme/afternoon~dark.svg">
  <img src="Plume/Documentation.docc/Resources/Readme/afternoon.svg" width="100%" alt="Light as a feather. Memory with one GitHub page open: Plume with WebKit 276 megabytes, Brave 391, Plume with Chromium 423, Safari 520.">
</picture>

### Measured, not promised

With one GitHub page open, Plume needs 276 MB. Safari needs 520 MB. Here is how it compares, including the rows Plume doesn’t win.[^bench]

| | Plume, WebKit | Safari | Plume, Chromium | Brave |
|:--|--:|--:|--:|--:|
| Speedometer 3.1, higher is better | **41.5** | 41.1 | 36.5 | 41.2 |
| JetStream 3, higher is better | **332.1** | 331.0 | 298.7 | 308.9 |
| MotionMark 1.3.1, higher is better | **8,385** | 7,758 | 5,892 | 6,950 |
| Memory, Wikipedia page | **188 MB** | 450 MB | 418 MB | 276 MB |
| Memory, news front page | **269 MB** | 540 MB | 479 MB | 405 MB |
| Memory, GitHub page | **276 MB** | 520 MB | 423 MB | 391 MB |
| Processor power while scrolling | 13 mW | 17 mW | 63 mW | **11 mW** |

Chromium inside Plume scores lower than Brave. It also needs more power, because each of its frames passes through an extra copy. WebKit is the default.

[^bench]: Measured on 23 December 2026 on an M1 Max with macOS 27.3.1, on power, in Dark Mode, with empty profiles and the same page size. Plume was an optimized development build. Safari ran in the window of `safaridriver`, which may add processes of its own. Battery life hasn’t been measured. [Performance](Plume/Documentation.docc/Essentials/Performance.md) has the method, the number of runs and the earlier figures.

<br>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Plume/Documentation.docc/Resources/Readme/dusk~dark.svg">
  <img src="Plume/Documentation.docc/Resources/Readme/dusk.svg" width="100%" alt="Hardened to the core. Six protections, one inside another: App Sandbox, Hardened Runtime, platform restrictions, read-only system state, hardened heap and signed pointers.">
</picture>

### Enhanced Security, switched on

A browser runs strangers’ code all day. Plume uses Apple’s [Enhanced Security](https://developer.apple.com/documentation/xcode/enabling-enhanced-security-for-your-app) for its own process, so a memory bug has far fewer ways to become an attack.

| Layer | What it does |
|:--|:--|
| **App Sandbox** | Plume reaches only what it declares. No incoming connections |
| **Hardened Runtime** | No exceptions, so no other code can be injected or loaded |
| **Platform restrictions** | Closes known ways to attack the dynamic loader and Mach messages |
| **Read-only system state** | Memory the system uses for its own state can’t be rewritten |
| **Hardened heap** | Types are kept apart in memory, and guard objects catch the use of freed memory |
| **Signed pointers** | On `arm64e`, a forged pointer stops the app instead of steering it |
| **Swift 6, strict memory safety** | Every unsafe construct is marked, and any warning stops the build |

The habits matter as much as the hardware:

- **A click meant for a page can’t answer Plume.** Every question from a website waits half a second before you can agree. Refusing works at once.
- **Pictures are decoded elsewhere.** Site icons and previews go to a sandboxed service with no other rights.
- **Changed records don’t get trusted.** Saved permissions and proxy rules carry a receipt in the Keychain. If a file was swapped for an older one, Plume refuses it.
- **Nobody is watching.** There is no telemetry, no account and no server of ours.

<details>
<summary><b>Where the protection ends</b></summary>
<br>

Every browser has limits. These are Plume’s, in plain words.

- **Chromium’s main process runs outside the App Sandbox,** because CEF needs that. Its renderers use Chromium’s own sandbox. The Enhanced Security entitlements cover Plume and its services, not the prebuilt engine.
- **Chromium can be a few days behind Google Chrome.** WebKit doesn’t depend on this. It updates with macOS.
- **Chromium keeps its own storage** with its own encryption, not Plume’s.
- **Hardware memory tagging covers Plume and its own services,** on an M5, an A19 or later. It stops the program when freed or neighboring memory is touched. Chromium’s own processes don’t have it.
- **Nobody outside the project has audited Plume.**
- **No browser hides everything.** Sites still see your IP address, time zone and language.

[Security](Plume/Documentation.docc/Essentials/Security.md) has the full design and [Security Settings](Plume/Documentation.docc/Essentials/xcode-security-settings.md) records every switch, with the reason for each.

</details>

<br>

<img src="Plume/Documentation.docc/Resources/Readme/night.svg" width="100%" alt="Ready for quantum. A lattice of stars with a path between two points. Each saved password has its own post-quantum seal: ML-KEM-768, then HKDF-SHA256, then AES-256-GCM.">

### Post-quantum where it counts

Someone can copy an encrypted file today and wait for a computer that opens it. So Plume seals your saved passwords against that computer too, not only against today’s.

Every password gets a fresh **ML-KEM-768** secret. **HKDF-SHA256** turns it into a key, and **AES-256-GCM** locks the password to its site, its account and its space. The private half of the ML-KEM key is made in the Secure Enclave and can’t leave your Mac. Touch ID or your Mac’s password opens each login.

| What | How it’s protected |
|:--|:--|
| Saved logins and passkeys | **ML-KEM-768** in the Secure Enclave, then AES-256-GCM. A second AES-256-GCM layer hides names and sites |
| New passkeys | Signed with **ML-DSA-65** when the site accepts it, with P-256 when it doesn’t |
| Plume’s own updates | Signed twice, with Ed25519 **and ML-DSA-65**. Both must match |
| History, bookmarks, tabs and backups | AES-256-GCM with a random key from your Keychain |

> [!NOTE]
> Few websites accept ML-DSA-65 today, so most passkeys still use P-256. Plume’s settings name the ones that are quantum-resistant. For the connection to a website, the engine and the server choose the encryption, and Plume doesn’t claim more than it can see.

<br>

### Let an assistant look with you

Plume speaks the [Model Context Protocol](https://modelcontextprotocol.io). Claude, Codex or another local client can open a page in a separate, temporary window that you can see, while your own tabs stay out of reach. It starts off.

1. Turn on **Settings → General → Allow MCP assistants**.
2. Choose **Set Up…**, pick your client and copy the setup.
3. Restart the client, then ask it to open a page. Plume asks you first.

It reads only the lines visible in that window. When it looks for a phrase, Plume searches the whole page and scrolls to it. It can’t fill in a form, and it stops reading when it finds a password field. macOS 26 hides some fields inside a page’s own components from Plume, so there one can go unnoticed. macOS 27 shows them.

<details>
<summary><b>Set it up by hand, and what each choice allows</b></summary>
<br>

A client that uses `mcpServers` needs one entry named `plume`. The command is the program inside the app, with a single argument. Moving Plume to another folder needs a new entry.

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

- [Codex](https://developers.openai.com/codex/mcp/) shares one configuration between the app and the command line. Use the TOML section or the terminal command.
- [Claude Desktop](https://modelcontextprotocol.io/docs/develop/connect-local-servers) uses its own JSON file, and its local Code tab can use the same entry. The standalone [Claude Code](https://code.claude.com/docs/en/desktop) command needs its own registration, or a one-time `claude mcp add-from-claude-desktop`.

In Plume’s window:

- **Allow once** approves one visit. Press <kbd>Escape</kbd> to decline.
- **Automatic browsing**, then **Allow session**, stops asking for each step while the window stays visible. **Ask every time** brings the questions back.
- **JavaScript for this session** runs website scripts on WebKit pages until you disconnect. It’s unavailable in Chromium.
- **Stop** ends the connection. Turning off access in Settings ends every session.

An assistant can also propose a space, a bookmark, a link rule or an inactive proxy. You confirm each one in an ordinary window.

> [!CAUTION]
> What an assistant reads can go to the company behind it. Don’t sign in or enter anything private in that window. Client names are self-reported and can be faked.

[Browser](Plume/Documentation.docc/Flows/BrowserFlow.md) lists every tool, its arguments and its limits.

</details>

<br>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Plume/Documentation.docc/Resources/Readme/tomorrow~dark.svg">
  <img src="Plume/Documentation.docc/Resources/Readme/tomorrow.svg" width="100%" alt="iPhone and iPad are next. A drawing of an iPad and an iPhone with Plume. The same spaces and glass, made for your thumb.">
</picture>

### The next morning

A version for iPhone, iPad and the Mac App Store already builds from this code. It uses WebKit only and needs iOS 27, or macOS 26 on the Mac. [See how it differs](Plume/Documentation.docc/Essentials/AppStore.md). The direct download for the Mac keeps every feature.

<br>

### Build it yourself

You need a Mac with Apple silicon and macOS 26 or later, Xcode 27 or later, and Apple’s Metal Toolchain, which Xcode offers when it’s missing.

```bash
git clone https://github.com/ColeMacGrath/Plume.git
```

```bash
open Plume/Plume.xcodeproj
```

1. In **Xcode → Settings → Accounts → Manage Certificates**, add an Apple Development certificate for your own team.
2. Choose the **Plume** scheme and **My Mac**, then press **Run**.

The first build needs the internet. It downloads the pinned Chromium, verifies it and signs it with your team. Later builds work offline. You get **Plume Debug**, a separate app with its own data, so it never touches your real browsing.

> [!IMPORTANT]
> The scheme runs a script before it builds. Read the code of a copy you didn’t get from here before you press Run.

<details>
<summary><b>Signing, Release builds and Chromium updates</b></summary>
<br>

**Signing.** If `Local.xcconfig` is missing, the build saves the team you chose in Xcode there, or asks to use the only team on this Mac. If the first run reports a missing team, press Run again so Xcode reads the new file. To write it yourself, put this next to `Plume.xcconfig`. Git ignores it.

```
DEVELOPMENT_TEAM = <your team identifier>
PLUME_BUNDLE_ID = com.example.Plume
```

Choosing a team in Signing & Capabilities also writes it into `Plume.xcodeproj`. Don’t commit that line. Use your own bundle identifier if Xcode can’t register Plume’s. On iPhone and iPad the image helper answers only to the app it was built for, so change the names in `PlumeImageHelper/ImageHelperExtension.swift` too. A Debug run stops and says so if they differ.

**Release.** Debug needs nothing more. A Release build needs its own app identifier to reach the protected key of its data and to receive sign-ins from other apps. When this Mac has Plume’s provisioning profile, the build adds that signing by itself. That applies only to the direct Mac app. With another identifier, or for the App Store version, add your entitlements to `Local.xcconfig` as `PLUME_ENTITLEMENTS`. **Plume App Store** runs as Release, so it can open the same data as an installed Plume. Read [which build shares your data](Plume/Documentation.docc/Essentials/Testing.md#which-build-shares-your-data) before you press Run. Release builds both `arm64` and `arm64e`. iCloud sync also needs a [CloudKit container](Plume/Documentation.docc/Flows/SyncFlow.md).

**Chromium.** About once a week the build looks for a newer Chromium that `main` already adopted. The download starts after 30 seconds unless you choose **Not Now**, and the new version is used after you pull `main`. Each version stays on disk, because another copy of the project may still build with it. `python3 -IB PlumeEngine/runtime.py list` shows them with their size, and `remove` deletes them all. If a copy fails verification, find out why before you reinstall it with `python3 -IB PlumeEngine/runtime.py install`.

**Metal.** If Xcode doesn’t offer the toolchain, run `xcodebuild -downloadComponent MetalToolchain`.

</details>

<details>
<summary><b>Schemes, documentation and contributing</b></summary>
<br>

| Scheme | Use it for |
|---|---|
| **Plume** | The browser. It builds and embeds the Chromium service and its helpers |
| **Plume App Store** | The version for iPhone, iPhone Duo, iPad and the Mac App Store |
| **Lab** | Trying shelf and glass designs offline, without Chromium |

Choose **Product → Build Documentation** in Xcode for the full catalog, or read it here: [Plume](Plume/Documentation.docc/Plume.md) and [the Chromium engine](PlumeEngine/PlumeEngine.docc/PlumeEngine.md).

To change something, start with [AGENTS.md](AGENTS.md) and the [maintenance commands](AgentTools/README.md). Use the [platform checklist](Plume/Documentation.docc/Essentials/Testing.md#platform-coverage) to test each change on every affected Mac build and device layout. Use a Git clone, because a ZIP lacks the index the tools check. Read the scripts, then turn on the local checks once:

```bash
AgentTools/plume install
```

</details>

<details>
<summary><b>How updates arrive</b></summary>
<br>

A copy in an Applications folder looks for a new release when it starts, when you return to it and when you open **Plume → About Plume**. It checks both signatures and Apple’s notarization, then installs the update the next time you quit. To install it now and reopen Plume, choose **Update and Restart** in About and confirm.

With proxy rules, Plume downloads an update only when every rule allows the same way to GitHub. If one blocks it, two disagree, or a rule depends on part of the address, the update waits and you can download it yourself. Development builds and copies in other folders need manual updates. See [releases](AgentTools/Releases.md). There is no fixed release schedule.

</details>

<br>

<p align="center">
  Found a weakness? <a href="SECURITY.md">Report it privately</a>. &nbsp;·&nbsp; See <a href="CHANGELOG.md">what’s new</a>. &nbsp;·&nbsp; <a href="LICENSE">MIT License</a>
  <br><br>
  <sub>Made by one person, in the open. The window, iPad and iPhone above are drawings of the app with made-up websites.<br>Safari, WebKit, Mac, iPhone and iPad are trademarks of Apple. Chromium and Chrome are trademarks of Google. Plume is independent of both.</sub>
</p>
