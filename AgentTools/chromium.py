"""Inspect upstream metadata and quarantine new CEF archives for review.

    AgentTools/chromium.py             # report a newer build on the reviewed CEF branch
    AgentTools/chromium.py freshness   # compare the pin with Google's Chrome Extended channel

Plume follows CEF's Extended branch named by `cef_track` in PlumeEngine/Runtime.json. Only that
branch's stable Mac ARM64 minimal XZ package can become a pin. Builds from other branches are
ignored, whatever their order in the index. Moving to another branch is a reviewed migration.
"""
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
from urllib.parse import quote

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "PlumeEngine"))
import runtime

BASE = "https://cef-builds.spotifycdn.com/"
# Advisory only. It names the Chrome Extended milestones and their newest patches. It never picks bytes.
EXTENDED = ("https://versionhistory.googleapis.com/v1/chrome/platforms/mac_arm64/channels/extended/versions/all/"
            "releases?filter=endtime%3Dnone&order_by=version%20desc&pageSize=50")
CHROME = re.compile(r"[0-9]{1,6}(?:\.[0-9]{1,6}){3}")


class Unsupported(ValueError):
    """A build that exists in a form Plume can't use."""


class Incomplete(ValueError):
    """An entry whose package the publisher has not listed yet."""


def versions(value):
    match = re.fullmatch(r"([0-9]{1,6}(?:\.[0-9]{1,6}){2})\+g[0-9a-f]{7,12}\+chromium-"
                         r"([0-9]{1,6}(?:\.[0-9]{1,6}){3})", value)
    if not match:
        raise ValueError("Unexpected CEF version")
    cef, chrome = (tuple(map(int, part.split("."))) for part in match.groups())
    if cef[0] != chrome[0]:
        raise ValueError("Inconsistent Chromium milestone")
    return chrome, cef


def track(data):
    """The reviewed CEF branch as (milestone, branch number). Only a reviewed commit changes it."""
    value = data.get("cef_track")
    if (type(value) is not dict or set(value) != {"channel", "milestone", "branch"} or value["channel"] != "extended"
            or type(value["milestone"]) is not int or not 100 <= value["milestone"] <= 9999
            or type(value["branch"]) is not int or not 1000 <= value["branch"] <= 999999):
        raise ValueError("Invalid CEF track")
    return value["milestone"], value["branch"]


def package(item, version):
    """The single minimal package of an entry, with a URL built here. Never trust index URLs."""
    files = item.get("files")
    if type(files) is not list:
        raise ValueError("Invalid CEF archive record")
    minimal = [record for record in files if type(record) is dict and record.get("type") == "minimal"]
    if not minimal:
        raise Incomplete("Incomplete CEF entry: the newest build lists no minimal package yet")
    if len(minimal) != 1:
        raise ValueError("Invalid CEF archive record")
    record, = minimal
    name = f"cef_binary_{version}_macosarm64_minimal.tar.xz"
    size, sha1 = record.get("size"), record.get("sha1")
    if record.get("name") != name:
        if isinstance(record.get("name"), str) and record["name"].startswith(name.removesuffix("tar.xz")):
            raise Unsupported("Unsupported CEF archive format")
        raise ValueError("Invalid CEF archive record")
    if type(size) is not int or not 0 < size <= 512 << 20 or type(sha1) is not str or not re.fullmatch("[0-9a-f]{40}", sha1):
        raise ValueError("Invalid CEF archive record")
    return dict(version=version, file=name, url=BASE + quote(name), sha1=sha1, bytes=size)


def branch_builds(index, milestone, branch, channel="stable"):
    """Mac ARM64 entries of one channel on one branch, by version. Unreadable entries elsewhere are irrelevant.

    Every entry on the branch, old ones too, needs a readable version, a matching Chromium version and the same
    files as any repeated entry. What the files are is checked only for the newest build and the pin.
    """
    rows = index["macosarm64"]["versions"]
    if type(rows) is not list or len(rows) > 20000:
        raise ValueError("Invalid CEF index")
    found = {}
    for item in rows:
        if type(item) is not dict or item.get("channel") != channel or type(item.get("cef_version")) is not str:
            continue
        version = item["cef_version"]
        try:
            chrome, _ = versions(version)
        except ValueError:
            if f"chromium-{milestone}.0.{branch}." in version:
                raise ValueError("Malformed CEF entry on the tracked branch") from None
            continue
        if (chrome[0], chrome[2]) != (milestone, branch):
            continue
        if item.get("chromium_version", ".".join(map(str, chrome))) != ".".join(map(str, chrome)):
            raise ValueError("Inconsistent Chromium version")
        if json.dumps(found.setdefault(version, item).get("files"), sort_keys=True) != json.dumps(item.get("files"), sort_keys=True):
            raise ValueError("Conflicting CEF records")
    return found


def newest(builds):
    """The single highest (Chromium, CEF) version. Equal numbers with different hashes are ambiguous."""
    keys = {version: versions(version) for version in builds}
    top = max(keys.values())
    latest = [version for version, key in keys.items() if key == top]
    if len(latest) != 1:
        raise ValueError("CEF rollback or ambiguous rebuild")
    return latest[0]


def candidate(index, pin, branch):
    """Return the newest build on the reviewed branch when it is newer than the pin, otherwise None."""
    milestone, number = branch
    old_chrome, old_cef = versions(pin["version"])
    if (old_chrome[0], old_chrome[2]) != (milestone, number):
        raise ValueError("The pin is outside the tracked CEF branch")
    builds = branch_builds(index, milestone, number)
    if not builds:
        raise ValueError("No stable CEF build on the tracked branch")
    version = newest(builds)
    entry = package(builds[version], version)
    if pin["version"] in builds:
        listed = package(builds[pin["version"]], pin["version"])
        if any(pin[key] != value for key, value in listed.items()):
            raise ValueError("CEF index disagrees with the approved pin")
    if version == pin["version"]:
        return None
    chrome, cef = versions(version)
    if chrome < old_chrome or cef <= old_cef:
        raise ValueError("CEF rollback or ambiguous rebuild")
    return entry


def releases(reply):
    """Newest Chrome Extended patch for each milestone, with the date it began serving."""
    rows = reply.get("releases") if type(reply) is dict else None
    if type(rows) is not list or not 0 < len(rows) <= 200:
        raise ValueError("Invalid Chrome release reply")
    newest = {}
    for row in rows:
        version = row.get("version") if type(row) is dict else None
        if type(version) is not str or not CHROME.fullmatch(version):
            raise ValueError("Invalid Chrome release reply")
        serving = row.get("serving", {})
        start = serving.get("startTime", "") if type(serving) is dict else None
        if type(start) is not str or not re.fullmatch(r"(?:[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:.]{1,18}Z)?", start):
            raise ValueError("Invalid Chrome release reply")
        key = tuple(map(int, version.split(".")))
        if key > newest.get(key[0], ((), ""))[0]:
            newest[key[0]] = key, start[:10] or "an unknown date"
    return newest


def freshness(index, data, reply):
    """Return report lines and whether the owner must act: a migration is due or the branch ended."""
    milestone, branch = track(data)
    chrome, _ = versions(data["cef"]["version"])
    extended = releases(reply)
    pinned = ".".join(map(str, chrome))
    lines, failed = [f"Tracking CEF Extended {milestone} (branch {branch}); pinned Chromium {pinned}."], False
    if milestone not in extended:
        lines.append(f"Tracked branch ended: Chrome Extended no longer serves {milestone}. Migrate now.")
        failed = True
    else:
        latest, since = extended[milestone]
        if latest > chrome:
            lines.append(f"CEF pin {pinned} lags Chrome Extended {'.'.join(map(str, latest))} (serving since {since}). "
                         "Inspection adopts a CEF build on this branch when one is published.")
        else:
            lines.append("The pin matches Chrome Extended on the tracked branch.")
    for later in sorted(m for m in extended if m > milestone):
        ready, problem = published(index, later, extended[later][0][2])
        if ready:
            lines.append(f"Migration due: CEF {ready} is a stable build of Chrome Extended {later}.")
            failed = True
            continue
        if problem:
            lines.append(f"CEF lists a stable build of Chrome Extended {later}, but Plume can't use its entry: "
                         f"{problem}.")
            # Waiting is right for a build that is still being published. Contradictions need a person.
            failed = failed or not isinstance(problem, (Unsupported, Incomplete))
        else:
            lines.append(f"Chrome Extended {later} has no stable CEF Mac ARM64 XZ build yet.")
        beta, problem = published(index, later, extended[later][0][2], "beta")
        if beta:
            lines.append(f"Preflight: CEF beta {beta} is available. Compare its headers and wrapper with the "
                         "vendored set now. Never pin a beta.")
        elif problem:
            lines.append(f"CEF lists a beta of Chrome Extended {later}, but its entry can't be read: {problem}.")
    lines += unmatched(index, milestone, {number: key[2] for number, (key, _) in extended.items()})
    return lines, failed


def unmatched(index, milestone, extended):
    """Later Extended milestones that CEF publishes on a branch Chrome Extended does not serve, or not yet."""
    seen = {}
    for item in index["macosarm64"]["versions"]:
        if type(item) is not dict or item.get("channel") != "stable" or type(item.get("cef_version")) is not str:
            continue
        try:
            chrome, _ = versions(item["cef_version"])
        except ValueError:
            continue
        # Extended is every fourth milestone. The builds between them are never candidates.
        if chrome[0] > milestone and not (chrome[0] - milestone) % 4 and extended.get(chrome[0]) != chrome[2]:
            seen.setdefault((chrome[0], chrome[2]), item["cef_version"])
    return [f"CEF {version} is stable, but Chrome Extended "
            + (f"serves branch {extended[number]} of {number}." if number in extended else f"does not list {number} yet.")
            + " No migration until both agree." for (number, _), version in sorted(seen.items())]


def published(index, milestone, branch, channel="stable"):
    """Advisory lookup of a later branch: its newest usable build, or why its entry can't be used.

    Both are None when the publisher lists nothing on that branch.
    """
    try:
        builds = branch_builds(index, milestone, branch, channel)
        if not builds:
            return None, None
        version = newest(builds)
        if channel == "stable":
            package(builds[version], version)
        return version, None  # A beta is a notice only. Its package name never becomes a pin.
    except ValueError as problem:
        return None, problem


def fetch(url, path, size):
    subprocess.run(["/usr/bin/curl", "-q", "--fail", "--silent", "--show-error", "--proto", "=https",
                    "--tlsv1.2", "--max-time", "300", "--max-filesize", str(size), "--output", str(path),
                    "--location", "--max-redirs", "0", url], check=True)
    if path.stat().st_size > size:
        raise ValueError("Response exceeds limit")


def inspect_archive(entry, folder):
    """Return an observed digest. The publisher's SHA-1 cannot authorize a build."""
    archive = folder / "candidate"
    fetch(entry["url"], archive, entry["bytes"])
    if archive.stat().st_size != entry["bytes"] or runtime.digest(archive, "sha1") != entry["sha1"]:
        raise ValueError("Candidate does not match index")
    return runtime.digest(archive, "sha256")


def report(lines, failed):
    """Print the report and, on GitHub Actions, add it to the job summary as warnings."""
    actions = os.environ.get("GITHUB_ACTIONS") == "true"
    for line in lines:
        print(("::warning::" if actions and line != lines[0] and "matches" not in line else "") + line)
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if actions and summary:
        with open(summary, "a") as output:
            output.write("### Chromium engine freshness\n\n" + "".join(f"- {line}\n" for line in lines))
    if failed:
        sys.exit("The tracked CEF branch needs a reviewed migration")


def main():
    if sys.argv[1:] not in ([], ["freshness"]):
        sys.exit(__doc__)
    data = runtime.manifest()
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp)
        index = folder / "index.json"
        fetch(BASE + "index.json", index, 64 << 20)
        index = json.loads(index.read_bytes())
        if sys.argv[1:] == ["freshness"]:
            reply = folder / "extended.json"
            fetch(EXTENDED, reply, 1 << 20)
            report(*freshness(index, data, json.loads(reply.read_bytes())))
            return
        entry = candidate(index, data["cef"], track(data))
        if entry:
            entry["sha256"] = inspect_archive(entry, folder)
            print("Observed only. Independently review before pinning.")
            print(json.dumps(entry, indent=2))
            sys.exit("A newer CEF build on the tracked branch requires review")
        print("The pin is the newest stable CEF build on the tracked branch")


if __name__ == "__main__":
    main()
