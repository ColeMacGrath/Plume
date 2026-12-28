"""Build the App Store version and refuse anything in it that belongs only to the direct download."""
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from project import require, require_native, run

# Traces of Chromium, the updater, the assistant, proxies and threat lookups. Each names a file or service, not a word.
FORBIDDEN = re.compile(
    r"Chromium Embedded|PlumeEngine|libcef|\bcef_[a-z]|safebrowsing\.googleapis|BrowserUpdates|UpdateFolder|appcast"
    r"|KeychainProxyCredentials|LocalProxyStore|api\.github\.com")
PLATFORMS = {"ios": "generic/platform=iOS", "macos": "generic/platform=macOS"}


def private_names(src):
    """Every private switch of the direct download. They all live in one file."""
    text = (src / "Plume/Utilities/Engine/PrivateWebKit.swift").read_text()
    names = {name.rstrip(":") for name in re.findall(r'"(_[A-Za-z][A-Za-z0-9]+:?)"', text)}
    require(names, "PrivateWebKit.swift lists no private switch. Update AgentTools/store.py.")
    return names


def leftovers(words, private):
    """Forbidden traces among the strings of a finished app."""
    exact = {word.rstrip(":") for word in words}
    return sorted((exact & private) | {word[:120] for word in words if FORBIDDEN.search(word)})


def inspect(app, private):
    """Check one finished app."""
    contents = app / "Contents" if (app / "Contents").is_dir() else app
    info = plistlib.loads((contents / "Info.plist").read_bytes())
    binary = (contents / "MacOS" if contents != app else app) / info["CFBundleExecutable"]
    words = subprocess.check_output(["xcrun", "strings", "-a", str(binary)]).decode(errors="replace").splitlines()
    found = leftovers(words, private)
    require(not found, f"{app.name} carries parts that the App Store doesn't allow: {', '.join(found[:12])}")
    # The fourth number counts Chromium updates, so it belongs only to the direct download.
    require(re.fullmatch(r"\d+\.\d+\.\d+", info.get("CFBundleShortVersionString", "")) and "PlumeRelease" not in info,
            f"{app.name} needs a version of three numbers.")
    linked = subprocess.check_output(["xcrun", "otool", "-L", str(binary)]).decode()
    require("PrivateFrameworks" not in linked, f"{app.name} links a private framework.")
    require(not any(contents.rglob("*.framework")), f"{app.name} embeds a framework.")
    require(any(contents.rglob("PrivacyInfo.xcprivacy")), f"{app.name} has no privacy manifest.")
    # App Store Connect refuses an upload with an unnamed extension, although Xcode builds it without a warning.
    for part in contents.rglob("*.appex"):
        named = plistlib.loads((part / "Info.plist").read_bytes()).get("CFBundleDisplayName")
        require(named, f"{part.name} has no display name.")
    if contents == app:
        points = plistlib.loads((app / "Extensions/Plume.appexpt").read_bytes())
        require(all(point.get("EXRequiresEnhancedSecurity") is True
                    for point in points.values() if isinstance(point, dict)),
                "The picture helper on iPhone and iPad must require Enhanced Security.")


def check_store(src, derived, logs):
    """Build both App Store apps for real devices, without a signature, and inspect them."""
    require_native(src)
    for name, destination in PLATFORMS.items():
        log = logs / f"store-{name}.log"
        run(["xcodebuild", "-project", "Plume.xcodeproj", "-scheme", "Plume App Store", "-configuration", "Release",
             "-destination", destination, "-derivedDataPath", str(derived / name), "CODE_SIGNING_ALLOWED=NO", "build"],
            log, src)
        require(not re.search(r"(?m)\bwarning: ", log.read_text(errors="replace")), f"Warnings. Inspect {log}.")
        apps = [app for app in (derived / name / "Build/Products").rglob("Plume.app")]
        require(len(apps) == 1, "The App Store app wasn't built.")
        inspect(apps[0], private_names(src))


if __name__ == "__main__":
    if len(sys.argv) == 2:
        inspect(Path(sys.argv[1]), private_names(Path(__file__).resolve().parent.parent))
        print("Nothing in this app belongs only to the direct download.")
    else:
        with tempfile.TemporaryDirectory(prefix="plume-store-") as folder:
            root = Path(folder)
            check_store(Path(__file__).resolve().parent.parent, root / "derived", root)
        print("Both App Store apps build without warnings and hold nothing from the direct download.")
