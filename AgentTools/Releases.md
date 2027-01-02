# Chromium and Plume releases

The workflow in [chromium.yml](../.github/workflows/chromium.yml) runs on the default branch. A public repository still needs authenticated write access for the first push. Hosting releases requires no SSH key or long-lived GitHub token.

## Automatic engine updates

At 08:27 UTC daily and on main pushes, inspection considers only stable Mac ARM64 minimal XZ packages on the reviewed branch named by `cef_track` in `PlumeEngine/Runtime.json`. It takes the highest Chromium and then CEF version on that branch, whatever the order of the index. Other branches are ignored, so an upload elsewhere cannot block a release. Every entry on the branch, old ones too, needs a readable version, a matching Chromium version and the same files wherever it is repeated. Otherwise the run stops, because a list that contradicts itself can’t name the newest build. What the files are is checked only for the newest build and for the pin. The error says whether the branch has no build, the newest entry has no package yet, or its format can’t be used. A new release needs a verified commit on the official CEF release branch that follows the pinned commit, an archive within a quarter of the pinned size, a matching Chromium compatibility declaration and the exact Chromium source tag. The publisher supplies the archive, size and SHA-1. Plume computes SHA-256, checks the generated version header against a local template and requires all other vendored files to match. Each job that compiles, signs or publishes reproduces the same Git revision by itself. The Mac downloads the archive again, verifies both hashes and checks the embedded file list before building.

These checks trust the binary publisher. A verified source commit cannot establish that the publisher compiled those exact bytes. Changes to headers, wrapper code or runtime layout beyond the typed version fields stop automation. Review new APIs, sandbox behavior, file lists and licenses before adapting the integration. Extension updates stay separately pinned.

### Branch policy and freshness

Plume follows CEF's Extended branches, every fourth Chromium milestone such as 156, 160 and 164. CEF keeps them patched for about eight weeks. Its other stable branches stop after about two weeks. Its LTS branches receive only platform-agnostic fixes and currently lack Mac ARM64 builds. See [CEF branches](https://chromiumembedded.github.io/cef/branches_and_building). Automation can change the pin within the branch but never `cef_track`. New patches on the tracked branch arrive automatically. The branch moves about every eight weeks, as soon as CEF publishes a stable Mac ARM64 XZ build of the next Extended milestone, not when the old branch nears its end. Never pin a beta.

The scheduled run also compares the pin with Google's Chrome Extended channel using the public [VersionHistory API](https://developer.chrome.com/docs/web-platform/versionhistory/guide). The bounded reply is advisory and never selects an archive. The job summary reports when CEF has not yet published Chrome's newest Extended patch. It suggests a preflight when CEF publishes a beta of the next Extended milestone. Compare that beta's headers and wrapper with the vendored set without changing the pin, so the migration is ready on the day CEF marks it stable. It also names an entry of the next milestone that Plume can’t use and why, and a milestone that only one of the two lists has, or that they put on different branches. The job fails without blocking a release when CEF publishes a stable XZ build of a newer Extended milestone, when its entry contradicts itself, or when the tracked milestone leaves Chrome Extended. Then migrate that week. Update the vendored headers and wrapper from the verified archive, adapt the engine, recheck the Blink feature names and privacy switches, and confirm that an idle engine makes no unexpected external requests. Regenerate `Runtime.xcfilelist` with `runtime.py install` and change `cef_track` with the pin in one reviewed commit. Run `python3 -IB AgentTools/chromium.py freshness` for the same report locally.

Only the publishing job can write releases or pull requests. After testing, notarization and attestations, it pushes the verified three-file revision to its own automation branch. It opens a pull request against the exact main revision and merges only a non-draft PR created by the Actions bot for that head. It never submits an approval. Publication requires the expected two parents and the tested source tree at the new main tip. A concurrent change or failed merge blocks publication. The bot token avoids a recursive push run.

The release tag and signed manifest identify the tested commit on the PR branch. The workflow attestation identifies the original triggering commit. A normal main release uses the same revision for both. Never force-push or reuse an older build.

### What can happen between the checks

GitHub offers no single step for all of this, so know what each check can prevent and what it only notices.

| Moment | What protects it | If it goes wrong |
|---|---|---|
| Main changes just before the merge | GitHub compares only the head of the pull request, not its base. Plume checks main right before | The merge can include that change. The parents and the source tree then differ from the tested ones, so nothing is published |
| Main changes after the merge | Main must still be the merge commit when publication begins | Nothing is published |
| Publication stops halfway | The GitHub command makes a draft, adds both files and only then publishes | See below |

After an interruption, look before running anything again:

1. **Merged, no release and no tag.** Main has the new pin. Start a manual run on main.
2. **A draft without a tag.** Nobody received it. Delete the draft, then start a manual run.
3. **A published release with both files.** It is done. Check it as described in [Verify and recover](#verify-and-recover).
4. **A tag without a published release, or a release with one file.** The next run refuses to guess. Find out which build people could download. If nobody could, remove that tag and the draft and start a manual run, which gets a higher number.

Never add a file to an immutable release or move its tag.

On a main push or manual run, the hosted Apple silicon job verifies the pinned downloads and vendored files and compiles the installer. Publication runs build and test signed Debug and build the signed Release. Other runs use ad hoc compilation for both configurations and cannot publish. When inspection found a newer engine, they compile that proposal instead of the pin on main, and the job summary names the revision, the engine and which of the two it was. A scheduled run compiles only when it can publish. Use a clean runner with Xcode 27.3 and no local signing file. Both jobs reject Swift package dependencies before compilation and check for unexpected package checkouts. Keep the Plume and CEF license notices and the pinned engine verification.

## Version numbers

MARKETING_VERSION in Plume.xcconfig is the version of Plume itself and always has three numbers, such as 0.0.1. The App Store uses it as it is. Raise it by hand for an update of Plume.

Only GitHub releases have a fourth number, which counts Chromium updates since that version. The workflow adds it and never writes it into the project. It starts at zero, so the first release of 0.0.1 is 0.0.1.0. The workflow compares the pinned CEF version with the last immutable release and adds one for a new engine. The number has no limit, so 0.0.1.99 becomes 0.0.1.100. Raising the version to 0.0.2 starts again at 0.0.2.0, including when the engine changes in the same push. Other pushes keep the published version and get a higher internal build number. A failed attempt never uses up a number.

| Where | Example: 0.0.1 after twelve Chromium updates |
|---|---|
| Plume.xcconfig and the App Store | 0.0.1 |
| Title of the GitHub release, About and update notices in the direct download | 0.0.1.12 |
| `CFBundleShortVersionString` in both apps | 0.0.1, because [Apple requires three numbers](https://developer.apple.com/documentation/bundleresources/information-property-list/cfbundleshortversionstring) |
| `PlumeRelease` in the direct download | 0.0.1.12 |

The signed feed carries both as `version` and `release`. `AgentTools/store.py` refuses an App Store app with a fourth number.

Releases up to 0.1.x used the third number for Chromium. The first release after one of them may start at a lower version. This exception ends by itself with that release.

The release title records the visible version and build. A separate CEF line in the notes records the engine. Missing or inconsistent history, engine rollbacks and lower versions block publication. The newest release must belong to the newest `build-` tag. A list without releases counts as the first publication only when there is no such tag either. Run `python3 -IB AgentTools/test_release_version.py` for offline examples.

### Start the history again

Removing old releases on purpose leaves their tags behind, and the next run stops because it can’t tell that from a lost history. Keep the tags. They prove which build numbers are taken and hold the security floor that people already received.

1. Note the newest tag, for example `build-25`.
2. Set the repository variable `PLUME_RESTART` to exactly that name.
3. Publish. The version counts from zero again, and the build number keeps rising.
4. Delete the variable. It means nothing once a newer tag exists.

## Test the browser

Run `AgentTools/browser-check` from a personal development checkout. The release job prepares the same signed Debug host with `build-for-testing`. It then deletes the temporary keychain, lists the runner's own keychains again and ends the step holding credentials. It checks both and stops if either failed, so no test ever starts beside a signing key. A failed build stays the reported failure, with the failed cleanup named after it. Chromium keeps the key for its cookies in a listed keychain, so the restart test needs that list. A new step uses `test-without-building` before uploading either asset. It requires results for the two-page test as well as the Chromium, download, protection, update, assistant and link privacy suites. The same-space session, confirmed port change and local resource filter tests must each report a pass. A failed, skipped or missing test blocks publication.

The hosted runner reports a failed suite, a test name matched against the checked-in test source and a line number when available. Unrecognized names fall back to the suite. Keep result bundles, test arguments, paths and assertion messages private. Reproduce failures locally with the same commit and test selection.

The page test uses the embedded CEF service, isolated storage and two in-memory responses. It checks the engine version, committed URL, first paint, script denial and expected title. A pending initial service handshake gets one more attempt after twelve seconds. A committed page, wrong title or explicit failure never earns a retry. The fixtures are excluded from Release. The job separately extracts the shipping ZIP, verifies its notarized code and checks the manifest against the embedded public keys. These tests cannot guarantee compatibility with every site.

## Configure GitHub once

For upstream release administration, use the authorized personal GitHub CLI account. Run `bash AgentTools/configure-actions` to set and read back the token defaults. The command checks the owner and administrator access on github.com and leaves account credentials unchanged.

Require a pull request to update main with no bypass, deletion or force pushes. Keep merge commits available. The upstream ruleset requires a pull request with zero additional reviewers. Enable GitHub’s combined Actions switch for creating and approving PRs so the publisher can create them. Restrict writes to the owner and review the workflow, build scripts, dependencies and signing code before merging. Use read-only default Actions permissions and require pinned action revisions. Restrict the production-release environment to main. This repository publishes automatically without a separate reviewer. Limit write access to trusted release maintainers. Keep signing secrets in that environment only. Anyone able to change trusted build code can compromise a signing job. Use a personal Developer ID Application certificate, never an enterprise team.

| Environment secret | Value |
|---|---|
| PERSONAL_TEAM | Personal Apple team identifier |
| DEVELOPER_ID_PROFILE | Base64 of the macOS Developer ID provisioning profile for the Plume app ID, production CloudKit container and signing certificate |
| DEVELOPER_ID_P12 and P12_PASSWORD | Base64 of the password-protected Developer ID Application PKCS#12 export, and its password |
| NOTARY_KEY, NOTARY_ID and NOTARY_ISSUER | Base64 of the personal team's App Store Connect API private key, its key ID and issuer UUID |
| ED_SEED and ML_SEED | Two independent Base64-encoded 32-byte random seeds, generated once and backed up securely offline |

Keep all credentials out of files in Git, shell history, logs and chat. Keep the same seeds between builds. The public keys are derived during signing and sealed in Plume. Changing either seed without the transition below strands existing clients. If a key is lost or compromised, disable publishing and deliver a newly verified installation manually. Do not relax signature checks.

### Replace the update keys

1. Check that every copy in use has a build that understands `nextKeys`. Older copies need a manual installation.
2. Generate two new seeds and back them up offline. Add them to the same environment as `NEXT_ED_SEED` and `NEXT_ML_SEED`. One without the other stops the release.
3. Publish as usual. The app then contains the new public keys, and the feed is signed by both pairs and names the new keys.
4. Keep both pairs until the copies in use have moved. Then store the new seeds as `ED_SEED` and `ML_SEED` and delete the two `NEXT` secrets.

A thief with the current pair can do the same, so this replaces keys in good order and never recovers from a stolen pair.

## Security notices

`AgentTools/advisory.json` holds what a person reviewed. Its contents are signed into each feed. A misspelled or impossible value stops the release.

| Field | Meaning |
|---|---|
| `secureBuild` | The oldest build without a serious problem, or `null`. Older copies call the update a security update and may download it over a hotspot. Never lower it. The release compares it with the file at the newest build tag and stops if it went down. |
| `systems` | The latest security release of each supported macOS from [Apple’s list](https://support.apple.com/en-us/100100). Change it with the next release after Apple publishes one. An old value only means a missing notice. |
| `chromium` | Reviewed decisions by exact CEF version, `true` for a confirmed issue and `false` to take it back. |

Each feed says for sixty days that it is current. If no release happens for that long, start a manual run, or About will say that its information is old.

When renewing the Developer ID certificate, issue a matching profile and update both secrets together. Verify that the production schema contains the encrypted bytes field `PlumeCollection.sealed`. Keep the profile outside the checkout. Its public authorization is embedded in the signed browser. The release job checks the certificate, team, expiration, production services and CloudKit linkage on both architectures before notarization and checks the entitlements and embedded profile again after extracting the final ZIP. Run `python3 -IB AgentTools/test_cloud_release.py` for offline rejection cases.

Verify the signing inputs and distribution rights. Test upgrades on disposable Developer ID installations on macOS 26 and later. Set the repository variable PLUME_RELEASES to enabled only when ready. A protected main push or manual run then requests the environment. The signing job uses a temporary keychain, builds the verified inputs, embeds the non-admin installer, checks signatures, obtains and staples Apple's ticket and signs the final archive digest. Only the final job has release write permission. It rechecks hashes and the current main revision, creates provenance attestations, and publishes Plume.zip and latest.json together. Build numbers use the workflow run number plus one. Preserve the workflow history. Replaying an old run must never replace a newer release.

## Verify and recover

The signed revision must match the full 64-character SHA-256 commit ID in this repository. Check both assets with GitHub CLI, for example `gh attestation verify Plume.zip --repo ColeMacGrath/Plume`. Inspect the signer workflow and revision. Verify the extracted ZIP with codesign and Gatekeeper. In an isolated account, confirm that a sandbox-created download passes through the installer and the resulting app passes `spctl --assess --type execute`. A failed assessment must preserve the installed app. Older installers that copy sandbox metadata need a one-time manual replacement from a verified release. Confirm the new engine launches on a clean account without a preinstalled runtime. Test normal quit, cancelled quit, a quick relaunch, unwritable destinations, translocation, offline use and a deliberately altered fixture. The browser never asks for admin access. Move Plume.app into Applications before expecting updates. If automatic installation is unavailable, use a separately verified full download. A rollback requires a new higher build containing reviewed corrections.

### About and normal quit

The release signer includes both forms of VERSION in the signed envelope and checks them against the extracted bundle. Early envelopes remain readable without those display fields. Build order alone controls replacement. To test the handoff, launch the helper through NSWorkspace from an isolated sandboxed host. It must initialize NSApplication before waiting for the host. Confirm that the host receives the launch reply promptly and that the helper swaps only after exit. A release with an older helper that times out may need a one-time manual installation of a verified fixed release.

After signing credentials are removed, the hosted Mac verifies the previous immutable release’s archive and checks its notarization and team. It stages the new archive from a separate sandbox and asks Launch Services to open the previous installer in a disposable Applications folder. Publication waits for the new build to pass signature and Gatekeeper checks there. A first release without a predecessor has no upgrade to exercise. Never run this check against an installed browser.

**Update and Restart** in About asks before quitting. A cancelled quit or a normal quit leaves no new request to reopen Plume. The installer consumes a one-use request for the exact signed build and digest, then reopens only after successful replacement and another signature check. Test this on an upgrade from a version that already offers the button.
