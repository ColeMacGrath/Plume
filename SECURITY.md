# Reporting a security problem

Please report a weakness in Plume privately. Don’t open a public issue, a pull request or a discussion about it, because that also tells people who would misuse it.

1. Open the [Security tab](https://github.com/ColeMacGrath/Plume/security) of this repository.
2. Choose **Report a vulnerability**. Only you and the maintainer can see the report.

## What helps

- The version and build. On the Mac they are in **Plume → About Plume**, on iPhone and iPad in **Settings**.
- The device and its system version, and whether Plume came from GitHub or the App Store.
- The engine of the page, WebKit or Chromium. iPhone, iPad and the App Store version use only WebKit.
- The steps that show the problem, and what someone could do with it.
- A small example page or file, if you have one.

Use test accounts and made-up data. Leave out real passwords, browsing history and other people’s information.

## What to expect

One person maintains Plume in their free time, so there is no guaranteed reply time and no reward. You will hear whether the problem was confirmed, and the fix names you if you want that. Please wait for the fix before you publish details.

## Versions

Only the latest release gets fixes. Copies from the App Store are updated by the App Store. A copy from GitHub in an Applications folder downloads an update, checks it and installs it on the next normal quit, so quit Plume once after About says that an update is ready. A copy anywhere else needs a manual download.

## Problems in the engines

- **WebKit** comes with macOS, iOS and iPadOS. Report its weaknesses to [Apple](https://security.apple.com). They are fixed by updating the system.
- **Chromium** is only in the copy from GitHub and comes from the [Chromium Embedded Framework](https://github.com/chromiumembedded/cef). Report weaknesses in Chromium to the [Chromium project](https://www.chromium.org/Home/chromium-security/reporting-security-bugs/). Plume adopts new builds as they appear.
- If Plume makes an engine less safe than it is by itself, report that here.

[Security](Plume/Documentation.docc/Essentials/Security.md) explains the design and the limits that are already known.
