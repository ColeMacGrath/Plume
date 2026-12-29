"""Resolve compatible CEF updates in a disposable checkout. Only the publisher can push."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from chromium import BASE, candidate, fetch, track, versions
import runtime


def require(ok, message):
    if not ok:
        raise ValueError(message)


def plausible(size, pinned):
    """A patch on the same branch barely changes in size. Anything else needs a person."""
    require(pinned * 3 // 4 <= size <= pinned * 5 // 4, "Unexpected CEF archive size")


def sources(version, get, pin):
    """Require a verified commit after the pinned one on CEF's release branch, and its exact Chromium tag."""
    chrome, _ = versions(version)
    short = version.split("+")[1][1:]
    api = "https://api.github.com/repos/chromiumembedded/cef/"
    branch = str(chrome[2])
    info = json.loads(get(api + "commits/" + short))
    commit = info["sha"]
    require(re.fullmatch("[a-f0-9]{40}", commit) and commit.startswith(short)
            and info["commit"]["verification"]["verified"] is True, "Unverified CEF source revision")
    compare = json.loads(get(api + "compare/" + commit + "..." + branch + "?per_page=1"))
    require(compare["status"] in ("identical", "ahead") and compare["merge_base_commit"]["sha"] == commit,
            "CEF revision is not on the release branch")
    # Version numbers come from the index. Only the source history shows that nothing was taken back.
    newer = json.loads(get(api + "compare/" + pin["cef_commit"] + "..." + commit + "?per_page=1"))
    require(newer["status"] == "ahead" and newer["merge_base_commit"]["sha"] == pin["cef_commit"],
            "CEF revision does not follow the pinned one")
    raw = "https://raw.githubusercontent.com/chromiumembedded/cef/" + commit + "/CHROMIUM_BUILD_COMPATIBILITY.txt"
    tag = "refs/tags/" + ".".join(map(str, chrome))
    require(re.findall(r"^\s*'chromium_checkout':\s*'([^']+)'", get(raw), re.M) == [tag], "CEF tag mismatch")
    record = get("https://chromium.googlesource.com/chromium/src/+/" + tag + "?format=JSON")
    require(record.startswith(")]}'\n"), "Bad Chromium response")
    chromium = json.loads(record[5:])["commit"]
    require(re.fullmatch("[a-f0-9]{40}", chromium), "Invalid Chromium revision")
    return dict(cef_commit=commit, chromium_commit=chromium)


def header(original, entry, number):
    """Generate only typed version literals. Reject changed APIs and arbitrary header text."""
    chrome, cef = versions(entry["version"])
    require(re.fullmatch("[1-9][0-9]{0,8}", number), "Invalid CEF commit number")
    require(re.fullmatch("[a-f0-9]{40}", entry["cef_commit"]), "Bad CEF commit")
    values = dict(CEF_VERSION=json.dumps(entry["version"]), CEF_COMMIT_NUMBER=number,
                  CEF_COMMIT_HASH=json.dumps(entry["cef_commit"]))
    values.update(zip(("CEF_VERSION_MAJOR", "CEF_VERSION_MINOR", "CEF_VERSION_PATCH"), cef))
    values.update(zip(("CHROME_VERSION_MAJOR", "CHROME_VERSION_MINOR", "CHROME_VERSION_BUILD",
                       "CHROME_VERSION_PATCH"), chrome))
    for key, value in values.items():
        original, count = re.subn("^#define " + key + " .+$", f"#define {key} {value}", original, flags=re.M)
        require(count == 1, "Missing or duplicate CEF field")
    return original


def apply(entry, number):
    """Materialize an exact version in this disposable checkout only."""
    data = runtime.manifest()
    require(set(data) == {"cef_track", "cef"}, "Unexpected engine manifest fields")
    plausible(entry["bytes"], data["cef"]["bytes"])
    record = dict(name=entry["file"], size=entry["bytes"], type="minimal", sha1=entry["sha1"])
    item = dict(channel="stable", cef_version=entry["version"], files=[record])
    expected = candidate(dict(macosarm64=dict(versions=[item])), data["cef"], track(data))
    require(expected and all(entry[key] == value for key, value in expected.items())
            and set(entry) == set(expected) | {"sha256", "cef_commit", "chromium_commit"}
            and re.fullmatch("[a-f0-9]{64}", entry["sha256"])
            and re.fullmatch("[a-f0-9]{40}", entry["chromium_commit"])
            and entry["cef_commit"].startswith(entry["version"].split("+")[1][1:]), "Invalid CEF update")
    project = runtime.REPOSITORY / "Plume.xcodeproj/project.xcproj"
    old = data["cef"]["version"]
    text = project.read_text()
    require(text.count(old) == 1, "Unexpected Xcode engine setting")
    new_header = header(runtime.HEADER.read_text(), entry, number)
    data["cef"] = entry
    runtime.HEADER.write_text(new_header)
    project.write_text(text.replace(old, entry["version"]))
    runtime.MANIFEST.write_text(json.dumps(data, indent=2) + "\n")


def inspect(folder, index, data):
    """Cross-check source metadata and compare the complete vendored subset before signing."""
    entry = candidate(index, data["cef"], track(data))
    if entry is None:
        return None

    def get(url):
        path = folder / "metadata"
        fetch(url, path, 8 << 20)
        return path.read_text()

    plausible(entry["bytes"], data["cef"]["bytes"])
    entry.update(sources(entry["version"], get, data["cef"]))
    archive = folder / "candidate"
    fetch(entry["url"], archive, entry["bytes"])
    entry["sha256"] = runtime.digest(archive, "sha256")
    runtime.verify(archive, entry)
    name = entry["file"].removesuffix(".tar.xz") + "/include/cef_version.h"
    with runtime.unpack(archive) as bundle:
        for member in runtime.bounded_members(bundle, expanded=2 << 30):
            if member.name == name:
                require(member.isfile() and 0 < member.size <= 8192, "Bad version header")
                raw = bundle.extractfile(member).read().decode("ascii")
                break
        else:
            raise ValueError("Missing CEF version header")
    number, = re.findall(r"^#define CEF_COMMIT_NUMBER ([0-9]+)$", raw, re.M)
    require(raw == header(runtime.HEADER.read_text(), entry, number), "CEF header format changed")
    apply(entry, number)
    runtime.verify_sources(archive, entry)
    return dict(entry=entry, number=number)


def commit():
    """Produce the same source revision on inspection, signing and publication runners."""
    def git(*args):
        return subprocess.check_output(["git", *args], text=True).strip()

    base = os.environ["GITHUB_SHA"]
    require(re.fullmatch("[0-9a-f]{64}", base) and git("rev-parse", "HEAD") == base,
            "Checkout differs from the workflow revision")
    files = ["CEF/include/cef_version.h", "Plume.xcodeproj/project.xcproj", "PlumeEngine/Runtime.json"]
    require(sorted(git("diff", "--name-only").splitlines()) == sorted(files)
            and not git("diff", "--cached", "--name-only"), "Unexpected changes in automated revision")
    date = str(int(git("show", "-s", "--format=%ct", base)) + 1) + " +0000"
    for role in ("AUTHOR", "COMMITTER"):
        os.environ["GIT_" + role + "_DATE"] = date
        os.environ["GIT_" + role + "_NAME"] = "github-actions[bot]"
        os.environ["GIT_" + role + "_EMAIL"] = "41898282+github-actions[bot]@users.noreply.github.com"
    git("diff", "--check")
    git("commit", "-m", "Update Plume to CEF " + runtime.manifest()["cef"]["version"], "--", *files)
    return git("rev-parse", "HEAD")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=("resolve", "apply"))
    args = parser.parse_args()
    require(os.environ.get("GITHUB_ACTIONS") == "true" and not Path("Local.xcconfig").exists(),
            "Use only a fresh Actions checkout")
    if args.mode == "apply":
        if os.environ["UPDATE"]:
            apply(**json.loads(os.environ["UPDATE"]))
            require(commit() == os.environ["REVISION"], "Engine revision changed after inspection")
        else:
            require(os.environ["GITHUB_SHA"] == os.environ["REVISION"], "Wrong source revision")
        pin = runtime.manifest()["cef"]
        require(pin["sha256"] == os.environ["DIGEST"] and pin["version"] == os.environ["ENGINE"],
                "Signing inputs differ from inspection")
        return
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp)
        index = folder / "index"
        fetch(BASE + "index.json", index, 64 << 20)
        update = inspect(folder, json.loads(index.read_bytes()), runtime.manifest())
        revision = commit() if update else os.environ["GITHUB_SHA"]
        require(re.fullmatch("[0-9a-f]{64}", revision), "Invalid revision")
        print("revision=" + revision)
        print("update=" + (json.dumps(update, separators=(",", ":")) if update else ""))
        print("digest=" + runtime.manifest()["cef"]["sha256"])
        print("engine=" + runtime.manifest()["cef"]["version"])


if __name__ == "__main__":
    main()
