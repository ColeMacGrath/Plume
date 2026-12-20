# A Public Repository

What goes into Git, and what never does.

## Overview

Anyone can read this repository, forever. Deleting something later doesn't help: it stays in the history and in copies.

### Never commit

- Keys, passwords, tokens, certificates, provisioning profiles.
- The Apple team identifier. It goes in `Local.xcconfig`, which Git ignores. The shared `.xcconfig` ends with `#include? "Local.xcconfig"`.
- The owner's name, email, home folder paths, device names, accounts, employer, or the sites they use.
  The owner approved the bundle identifier, commit attribution and the exact copyright notice in the app’s metadata and its privacy check.
- Real pages, cookies, history, captures, crash reports, logs or traces. Fixtures are made up and use `example.com`.
- Screenshots with real tabs, names or notifications in them.
- Other people's code, icons, fonts or pictures without a license that allows it.

`AgentTools/plume check` scans staged files for common secret formats, private paths and signing data. It cannot recognize every secret or inspect the content of binary fixtures. Inspect the complete staged diff and the origins of media. Use `AgentTools/plume install` in a trusted clone to enable the local pre-commit check. See <doc:Maintenance>.
If something private was committed, stop and tell the owner **before** anything is pushed. If it was a secret, it must be replaced, not just removed.

### What the source reveals

Security never depends on the code being hidden. Assume attackers read it. Keep a weakness that isn't fixed yet out of commit messages and public notes,
and tell the owner.

### Commits

- One finished change, one local commit. It builds and passes its tests by itself.
- The first line says what changed for the person using Plume, in under 70 characters. Below it, why, if that isn't obvious.
- Look at `git status` and the full staged diff first. Never force-add an ignored file.
- The project file and the shared scheme are committed. Personal Xcode files are not.
- Never rewrite history that was pushed. Only the owner pushes.

### For people who find it

- `README.md`: what Plume is, what it isn't (a personal project, without support or promises), what it needs, and how to build it with your own team.
- `LICENSE`: MIT. People may reuse the code if they keep the copyright notice.

### Publishing changes

Push ongoing work to a development branch. Merge a pull request into `main` only when ready to publish. Each protected main push requests a release. A newer main revision blocks publication of the older build. Automatic Chromium updates use a dedicated verified pull request.

### Versions

- Start a release line at a three-part version such as `0.1.0` in `Plume.xcconfig`. Each approved Chromium update advances the published patch by one. Moving to `0.2.0` resets the patch.
- A main push with the same engine and release line keeps the published version. Every release increases the internal build number so Plume can install those changes too.
- `CHANGELOG.md` has one plain line for each visible change.
