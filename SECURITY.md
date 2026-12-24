# Reporting a security problem

Please report a weakness in Plume privately. Don’t open a public issue, a pull request or a discussion about it, because that also tells people who would misuse it.

1. Open the [Security tab](https://github.com/ColeMacGrath/Plume/security) of this repository.
2. Choose **Report a vulnerability**. Only you and the maintainer can see the report.

## What helps

- The version and build from **Plume → About Plume**, and the version of macOS.
- The engine of the page, WebKit or Chromium.
- The steps that show the problem, and what someone could do with it.
- A small example page or file, if you have one.

Use test accounts and made-up data. Leave out real passwords, browsing history and other people’s information.

## What to expect

One person maintains Plume in their free time, so there is no guaranteed reply time and no reward. You will hear whether the problem was confirmed, and the fix names you if you want that. Please wait for the fix before you publish details.

## Versions

Only the latest release gets fixes. Plume installs it on the next normal quit when it is in an Applications folder.

## Problems in the engines

- **WebKit** comes with macOS. Report its weaknesses to [Apple](https://security.apple.com). They are fixed by updating macOS.
- **Chromium** comes from the [Chromium Embedded Framework](https://github.com/chromiumembedded/cef). Report weaknesses in Chromium to the [Chromium project](https://www.chromium.org/Home/chromium-security/reporting-security-bugs/). Plume adopts new builds as they appear.
- If Plume makes an engine less safe than it is by itself, report that here.

[Security](Plume/Documentation.docc/Essentials/Security.md) explains the design and the limits that are already known.
