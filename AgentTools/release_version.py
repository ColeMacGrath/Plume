"""Derive Plume's release number from main and its latest immutable public release."""
import json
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


def next_version(base, engine, build, releases):
    """Add the number of Chromium updates since this version of Plume to its three numbers."""
    version = numbers(base, 3)
    chrome, cef = versions(engine)
    if build <= 1 or not isinstance(releases, list):
        raise ValueError("Expected an increasing build and the release history")
    if not releases:
        return base + ".0"
    previous, = releases
    name = re.fullmatch(r"Plume ([0-9.]+) \(build ([1-9][0-9]*)\)", previous["name"])
    if (not name or previous["immutable"] is not True or previous["tag_name"] != "build-" + name[2]
            or int(name[2]) >= build):
        raise ValueError("Previous release is mutable, malformed or newer than the proposed build")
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
    version = next_version(base, engine, int(sys.argv[1]), json.load(sys.stdin))
    print("version=" + version)
    print("engine=" + engine)
