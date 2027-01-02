"""Derive Plume's release number from main and its latest immutable public release."""
import json
import os
from pathlib import Path
import re
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from chromium import versions
from runtime import manifest


def numbers(value, *counts):
    if not re.fullmatch(r"(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*))*", value) or value.count(".") + 1 not in counts:
        raise ValueError("Expected a release number with " + " or ".join(map(str, counts)) + " parts")
    return tuple(map(int, value.split(".")))


def newest(tags):
    """The highest build that has a tag, or zero before the first."""
    return max((int(found[1]) for tag in tags if (found := re.fullmatch(r"build-([1-9][0-9]*)", tag))), default=0)


def keep_floor(advisory, prior, build):
    """Refuse a lower secure build than the one people already received. Older copies would stop seeing its warning."""
    floor = advisory["secureBuild"]
    if floor is not None and (type(floor) is not int or not 0 < floor <= build):
        raise ValueError("The secure build must be an existing build")
    before = prior["secureBuild"] if prior is not None else None
    if before is not None and (floor is None or floor < before):
        raise ValueError(f"The secure build may not go below {before}")


def next_version(base, engine, build, releases, tags=(), restart=""):
    """Add the number of Chromium updates since this version of Plume to its three numbers.

    The tags are a second witness of the history. An empty list of releases next to old builds is a lost history, and a
    newer tag than the release is one that nobody explained. Only `restart`, which names that exact last build, lets a
    person begin again after removing releases on purpose. It means nothing for any later build.
    """
    version = numbers(base, 3)
    chrome, cef = versions(engine)
    last = newest(tags)
    if build <= 1 or build <= last or not isinstance(releases, list):
        raise ValueError("Expected an increasing build and the release history")
    if not releases:
        if last and restart != f"build-{last}":
            raise ValueError(f"No release explains the tag build-{last}. See Releases.md, Start the history again")
        return base + ".0"
    previous, = releases
    name = re.fullmatch(r"Plume ([0-9.]+) \(build ([1-9][0-9]*)\)", previous["name"])
    if (not name or previous["immutable"] is not True or previous["tag_name"] != "build-" + name[2]
            or int(name[2]) >= build):
        raise ValueError("Previous release is mutable, malformed or newer than the proposed build")
    if int(name[2]) != last:
        raise ValueError(f"The newest release is build {name[2]}, but the newest tag is build-{last}")
    prior = numbers(name[1], 3, 4)
    # Up to 0.1.x the third number counted Chromium updates. Only from there may the version start again lower.
    old_scheme = len(prior) == 3
    if old_scheme and prior[:2] != (0, 1):
        raise ValueError("Only 0.1 was published with three numbers")
    previous_engine, = [line[4:] for line in previous["body"].splitlines() if line.startswith("CEF ")]
    old_chrome, old_cef = versions(previous_engine)
    if (not old_scheme and version < prior[:3]) or chrome < old_chrome or cef < old_cef:
        raise ValueError("Version or engine would roll back")
    if engine != previous_engine and cef == old_cef:
        raise ValueError("Ambiguous CEF rebuild")
    if old_scheme or version > prior[:3]:
        return base + ".0"
    return f"{base}.{prior[3] + int(engine != previous_engine)}"


if __name__ == "__main__":
    base, = re.findall(r"^MARKETING_VERSION = ([0-9.]+)$", Path("Plume.xcconfig").read_text(), re.M)
    engine = manifest()["cef"]["version"]
    build = int(sys.argv[1])
    releases = json.load(sys.stdin)
    version = next_version(base, engine, build, releases, os.environ["TAGS"].split(),
                           os.environ.get("RESTART", ""))
    prior = os.environ["PRIOR_ADVISORY"]
    keep_floor(json.loads(Path("AgentTools/advisory.json").read_text()), json.loads(prior) if prior else None, build)
    print("version=" + version)
    if releases:
        # next_version accepted exactly one immutable release matching the highest numbered tag.
        print("previous=" + releases[0]["tag_name"])
