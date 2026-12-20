# A Public Repository

What goes into Git, and what never does.

## Overview

Keep private information out of every commit. Removing a file later leaves copies in existing clones and earlier revisions.

### Never commit

- Keys, passwords, tokens, certificates, provisioning profiles.
- The Apple team identifier. It goes in `Local.xcconfig`, which Git ignores. The shared `.xcconfig` ends with `#include? "Local.xcconfig"`.
- Personal information such as names, email addresses, home paths, hardware details, employers, accounts and browsing activity.
  The existing bundle identifier, Git attribution and exact app copyright in metadata and its privacy check are the only approved exceptions.
- Real pages, cookies, history, captures, crash reports, logs or traces. Fixtures are made up and use `example.com`.
- Screenshots with real tabs, names or notifications in them.
- Other people's code, icons, fonts or pictures without a license that allows it.

`AgentTools/plume check` scans staged files for common secret formats, private paths and signing data. It cannot recognize every secret or inspect the content of binary fixtures. Inspect the complete staged diff and the origins of media. Use `AgentTools/plume install` in a trusted clone to enable the local pre-commit check. See <doc:Maintenance>.
If something private was committed, stop and notify the repository owner **before** anything is pushed. If it was a secret, it must be replaced, not just removed.

### What the source reveals

Security never depends on the code being hidden. Assume attackers read it. Keep a weakness that isn't fixed yet out of commit messages and public notes,
and notify the maintainer privately.

### Commits

- One finished change, one local commit. It builds and passes its tests by itself.
- The first line says what changed for the person using Plume, in under 70 characters. Below it, why, if that isn't obvious.
- Look at `git status` and the full staged diff first. Never force-add an ignored file.
- The project file and the shared scheme are committed. Personal Xcode files are not.
- Never rewrite history that was pushed. Only the repository owner pushes.

### Public project files

Git keeps local history, hook receipts and private maintenance evidence under the Git directory. Check the published file list with `git ls-tree -r --name-only HEAD`. Keep shared schemes, `.github/workflows/` and `.gitignore` under version control.

The two test targets each bundle the same synthetic `Teal.mp4` clip for offline video playback. When changing it, verify the media and its metadata, then update both copies together. Keep recordings of real browsing out of fixtures.

- `README.md` describes supported systems, build requirements, individual signing and the release model.
- `LICENSE` contains the MIT terms. Keep the copyright and license notices when redistributing the code.

### Publishing changes

Push ongoing work to a development branch. Merge a pull request into `main` only when ready to publish. Each protected main push requests a release. A newer main revision blocks publication of the older build. Automatic Chromium updates use a dedicated verified pull request.

### Versions

- Start a release line at a three-part version such as `0.1.0` in `Plume.xcconfig`. Each approved Chromium update advances the published patch by one. Moving to `0.2.0` resets the patch.
- A main push with the same engine and release line keeps the published version. Every release increases the internal build number so Plume can install those changes too.
- `CHANGELOG.md` has one plain line for each visible change.
