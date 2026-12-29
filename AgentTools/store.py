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
    r"|KeychainProxyCredentials|LocalProxyStore|api\.github\.com|modelcontextprotocol|AssistantProtocol|BrowserAssistant")
PLATFORMS = {"ios": "generic/platform=iOS", "macos": "generic/platform=macOS"}
HELPER = "Images"
# Calls that need a declared reason, by Apple's category. A name in the import table is enough to need one.
REASONS = {
    "UserDefaults": r"_OBJC_CLASS_\$_NSUserDefaults|_CFPreferences\w+",
    "FileTimestamp": r"_f?getattrlist(?:at|bulk)?|_l?stat|_fstat(?:at)?|_NSFile(?:Creation|Modification)Date"
                     r"|_NSURL(?:ContentModification|Creation)DateKey",
    "SystemBootTime": r"_mach_absolute_time|_mach_continuous_time",
    "DiskSpace": r"_f?statv?fs|_NSFileSystem(?:Free)?Size|_NSURLVolume(?:Available|Total)Capacity\w*Key",
}


def private_names(src):
    """Every private switch of the direct download, including those with several parts. They all live in one file."""
    text = (src / "Plume/Utilities/Engine/PrivateWebKit.swift").read_text()
    names = {name.rstrip(":") for name in re.findall(r'"(_[A-Za-z][A-Za-z0-9]*(?::[A-Za-z0-9]+)*:?)"', text)}
    require(names, "PrivateWebKit.swift lists no private switch. Update AgentTools/store.py.")
    return names


def leftovers(words, private):
    """Forbidden traces among the strings of a finished app."""
    exact = {word.rstrip(":") for word in words}
    return sorted((exact & private) | {word[:120] for word in words if FORBIDDEN.search(word)})


def tool(*args):
    return subprocess.check_output(["xcrun", *args]).decode(errors="replace")


def plist(path, what):
    """A property list that is really a dictionary. An empty or damaged file counts as missing."""
    require(path.is_file() and not path.is_symlink(), f"{what} is missing.")
    try:
        data = plistlib.loads(path.read_bytes())
    except (plistlib.InvalidFileException, ValueError):
        data = None
    require(isinstance(data, dict) and data, f"{what} is empty or damaged.")
    return data


def declared(manifest, name):
    """The categories a privacy manifest gives a reason for."""
    require(manifest.get("NSPrivacyTracking") is False and manifest.get("NSPrivacyCollectedDataTypes") == []
            and not manifest.get("NSPrivacyTrackingDomains"), f"{name} must declare no tracking and no collected data.")
    rows = manifest.get("NSPrivacyAccessedAPITypes")
    require(isinstance(rows, list), f"{name} lists no accessed API types.")
    found = set()
    for row in rows:
        kind = row.get("NSPrivacyAccessedAPIType") if isinstance(row, dict) else None
        reasons = row.get("NSPrivacyAccessedAPITypeReasons") if isinstance(row, dict) else None
        require(isinstance(kind, str) and kind.startswith("NSPrivacyAccessedAPICategory") and isinstance(reasons, list)
                and reasons and all(isinstance(r, str) and re.fullmatch(r"[0-9A-F]{4}\.[0-9]", r) for r in reasons),
                f"{name} has an API category without a valid reason.")
        found.add(kind.removeprefix("NSPrivacyAccessedAPICategory"))
    return found


def programs(bundle):
    """Every Mach-O file inside, by its first bytes. A name or a permission proves nothing."""
    magic = (b"\xcf\xfa\xed\xfe", b"\xca\xfe\xba\xbe", b"\xca\xfe\xba\xbf")
    found = []
    for path in sorted(bundle.rglob("*")):
        require(not path.is_symlink(), f"{path.name} is a link.")
        if path.is_file():
            with path.open("rb") as stream:
                if stream.read(4) in magic:
                    found.append(path)
    return found


def check_program(binary, name, private, reasons):
    """One executable: nothing from the direct download, only public libraries, and a reason for what it calls."""
    found = leftovers(tool("strings", "-a", str(binary)).splitlines(), private)
    require(not found, f"{name} carries parts that the App Store doesn't allow: {', '.join(found[:12])}")
    require("PrivateFrameworks" not in tool("otool", "-L", str(binary)), f"{name} links a private framework.")
    archs = set(tool("lipo", "-archs", str(binary)).split())
    require("arm64" in archs and archs <= {"arm64", "arm64e"}, f"{name} has unexpected architectures.")
    imports = {line.split()[-1] for line in tool("nm", "-u", str(binary)).splitlines() if line.strip()}
    for kind, pattern in REASONS.items():
        used = sorted(item for item in imports if re.fullmatch(pattern, item))
        require(not used or kind in reasons, f"{name} uses {', '.join(used[:4])} without a declared {kind} reason.")


def inspect(app, private):
    """Check one finished app against the parts it must have. Anything extra or absent fails.

    This looks at contents only. It proves nothing about the signature, its entitlements or the review by Apple.
    """
    mac = (app / "Contents").is_dir()
    contents = app / "Contents" if mac else app
    info = plist(contents / "Info.plist", f"{app.name}'s Info.plist")
    host = info.get("CFBundleIdentifier")
    require(isinstance(host, str) and host, f"{app.name} has no identifier.")
    # The fourth number counts Chromium updates, so it belongs only to the direct download.
    require(re.fullmatch(r"\d+\.\d+\.\d+", info.get("CFBundleShortVersionString", "")) and "PlumeRelease" not in info,
            f"{app.name} needs a version of three numbers.")
    require(not any(contents.rglob("*.framework")), f"{app.name} embeds a framework.")
    manifest = contents / ("Resources/PrivacyInfo.xcprivacy" if mac else "PrivacyInfo.xcprivacy")
    reasons = declared(plist(manifest, f"{app.name}'s privacy manifest"), app.name)

    # Exactly one helper, the one that decodes pictures: a service on the Mac, an extension on iPhone and iPad.
    helpers = [path for path in contents.rglob("*") if path.suffix in (".xpc", ".appex", ".app", ".bundle", ".plugin")]
    expected = contents / ("XPCServices/PlumeImages.xpc" if mac else "Extensions/PlumeImageHelper.appex")
    require([str(path) for path in helpers] == [str(expected)],
            f"{app.name} must hold {expected.name} and no other helper.")
    inside = expected / "Contents" if mac else expected
    part = plist(inside / "Info.plist", f"{expected.name}'s Info.plist")
    require(part.get("CFBundleIdentifier") == f"{host}.{HELPER}", f"{expected.name} belongs to another app.")
    for key in ("CFBundleShortVersionString", "CFBundleVersion"):
        require(part.get(key) and part[key] == info.get(key), f"{expected.name} has another {key} than the app.")
    system, oldest = ("LSMinimumSystemVersion", "26.0") if mac else ("MinimumOSVersion", "27.0")
    for name, data in ((app.name, info), (expected.name, part)):
        require(data.get(system) == oldest, f"{name} must run from {oldest}.")
    if mac:
        require(isinstance(part.get("XPCService"), dict) and part["XPCService"].get("ServiceType") == "Application",
                f"{expected.name} must be a service of its own app.")
    else:
        # App Store Connect refuses an upload with an unnamed extension, although Xcode builds it without a warning.
        require(part.get("CFBundleDisplayName"), f"{expected.name} has no display name.")
        point = f"{host}.images"
        attributes = part.get("EXAppExtensionAttributes")
        require(isinstance(attributes, dict) and attributes.get("EXExtensionPointIdentifier") == point,
                f"{expected.name} doesn't belong to the app's own extension point.")
        points = plist(app / "Extensions/Plume.appexpt", "The list of extension points")
        require({key for key, value in points.items() if isinstance(value, dict)} == {point},
                f"{app.name} must offer exactly its own extension point.")
        require(points[point].get("EXRequiresEnhancedSecurity") is True,
                "The picture helper on iPhone and iPad must require Enhanced Security.")

    programs_folder = Path("MacOS") if mac else Path()
    known = {contents / programs_folder / info.get("CFBundleExecutable", ""): (app.name, reasons)}
    # A helper answers for its own calls, in a manifest of its own.
    own = inside / ("Resources/PrivacyInfo.xcprivacy" if mac else "PrivacyInfo.xcprivacy")
    known[inside / programs_folder / part.get("CFBundleExecutable", "")] = (
        expected.name, declared(plist(own, f"{expected.name}'s privacy manifest"), expected.name) if own.exists() else set())
    found = programs(app)
    require(set(found) == set(known), f"{app.name} has missing or unexpected programs: "
            + ", ".join(sorted(path.name for path in set(found) ^ set(known))))
    for binary, (name, allowed) in known.items():
        check_program(binary, name, private, allowed)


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
        print("The app holds its own parts only. Its signature and entitlements need a separate check.")
    else:
        with tempfile.TemporaryDirectory(prefix="plume-store-") as folder:
            root = Path(folder)
            check_store(Path(__file__).resolve().parent.parent, root / "derived", root)
        print("Both App Store apps build without warnings and hold nothing from the direct download.")
