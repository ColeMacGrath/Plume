"""Inspect upstream metadata and quarantine new stable archives for review."""
import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile
from urllib.parse import quote

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "PlumeEngine"))
import runtime

BASE = "https://cef-builds.spotifycdn.com/"


def versions(value):
    match = re.fullmatch(r"([0-9]{1,6}(?:\.[0-9]{1,6}){2})\+g[0-9a-f]{7,12}\+chromium-"
                         r"([0-9]{1,6}(?:\.[0-9]{1,6}){3})", value)
    if not match:
        raise ValueError("Unexpected CEF version")
    cef, chrome = (tuple(map(int, part.split("."))) for part in match.groups())
    if cef[0] != chrome[0]:
        raise ValueError("Inconsistent Chromium milestone")
    return chrome, cef


def candidate(index, pin):
    """Use only the newest stable Mac ARM64 minimal package. Never trust index URLs."""
    stable = next(item for item in index["macosarm64"]["versions"] if item["channel"] == "stable")
    version = stable["cef_version"]
    chrome, cef = versions(version)
    old_chrome, old_cef = versions(pin["version"])
    name = f"cef_binary_{version}_macosarm64_minimal.tar.xz"
    record, = [item for item in stable["files"] if item["type"] == "minimal"]
    size = record["size"]
    if (record["name"] != name or type(size) is not int or not 0 < size <= 512 << 20
            or not re.fullmatch("[0-9a-f]{40}", record["sha1"])):
        raise ValueError("Invalid CEF archive record")
    entry = dict(version=version, file=name, url=BASE + quote(name), sha1=record["sha1"], bytes=size)
    if version == pin["version"]:
        if any(pin[key] != value for key, value in entry.items()):
            raise ValueError("CEF index disagrees with the approved pin")
        return None
    if chrome < old_chrome or cef <= old_cef:
        raise ValueError("CEF rollback or ambiguous rebuild")
    return entry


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


def main():
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp)
        index = folder / "index.json"
        fetch(BASE + "index.json", index, 64 << 20)
        entry = candidate(json.loads(index.read_bytes()), runtime.manifest()["cef"])
        if entry:
            entry["sha256"] = inspect_archive(entry, folder)
            print("Observed only. Independently review before pinning.")
            print(json.dumps(entry, indent=2))
            sys.exit("New stable Chromium requires review of sources, pins and build settings")
        print("Stable CEF matches the reviewed version")


if __name__ == "__main__":
    main()
