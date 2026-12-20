"""Derive Plume's release number from main and its latest immutable public release."""
import json
from pathlib import Path
import re
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from chromium import versions
from runtime import manifest


def numbers(value):
    if not re.fullmatch(r"(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)", value):
        raise ValueError("Expected a three-part release number")
    return tuple(map(int, value.split(".")))


def next_version(base, engine, build, releases):
    major, minor, patch = numbers(base)
    chrome, cef = versions(engine)
    if patch or build <= 1 or not isinstance(releases, list):
        raise ValueError("Set a new release line with a zero patch and an increasing build")
    if not releases:
        return base
    previous, = releases
    name = re.fullmatch(r"Plume ([0-9.]+) \(build ([1-9][0-9]*)\)", previous["name"])
    if (not name or previous["immutable"] is not True or previous["tag_name"] != "build-" + name[2]
            or int(name[2]) >= build):
        raise ValueError("Previous release is mutable, malformed or newer than the proposed build")
    prior = numbers(name[1])
    previous_engine, = [line[4:] for line in previous["body"].splitlines() if line.startswith("CEF ")]
    old_chrome, old_cef = versions(previous_engine)
    if (major, minor) < prior[:2] or chrome < old_chrome or cef < old_cef:
        raise ValueError("Release line or engine would roll back")
    if engine != previous_engine and cef == old_cef:
        raise ValueError("Ambiguous CEF rebuild")
    if (major, minor) > prior[:2]:
        return base
    return f"{major}.{minor}.{prior[2] + int(engine != previous_engine)}"


if __name__ == "__main__":
    base, = re.findall(r"^MARKETING_VERSION = ([0-9.]+)$", Path("Plume.xcconfig").read_text(), re.M)
    engine = manifest()["cef"]["version"]
    version = next_version(base, engine, int(sys.argv[1]), json.load(sys.stdin))
    print("version=" + version)
    print("engine=" + engine)
