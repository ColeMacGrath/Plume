"""Conservative staged-change classification and checks for a public Mac browser."""
import json
import plistlib
import re
import subprocess
import unicodedata
from pathlib import Path

from layout import validate_layout
from project import require

CATALOG = "Plume/Documentation.docc/"
PRIVATE = re.compile(
    r"(?i)(^|/)(?:\.env(?:\..*)?|Local\.xcconfig|ExportOptions\.plist|\.mcp\.json|\.DS_Store|"
    r"\.codex|\.agents|\.claude|\.plume|xcuserdata|Steps|Design|tools|PLAN\.md|START-HERE\.md)(/|$)"
    r"|\.(?:key|p8|p12|pfx|pem|cer|crt|mobileprovision|provisionprofile|keychain(?:-db)?|sqlite(?:-.*)?|"
    r"har|store|log|trace|xcresult|xcarchive|app|ips|crash|memgraph|profdata|webarchive|mobileconfig)(/|$)")
SECRETS = re.compile(
    r"-----BEGIN [A-Z ]*PRIVATE KEY|/Users/(?!Shared\b|you\b|name\b|<)[\w.-]+"
    r"|\b(?:gh[pousr]_\w{30,}|github_pat_\w{20,}|AKIA[0-9A-Z]{16}|xox[abprs]-[\w-]{10,}|sk-[\w-]{20,})"
    r'|(?i:\b(?:password|passwd|secret|api_?key|token)\b\s*[:=]\s*"[^"\s]{8,}")'
    r'|(?:DEVELOPMENT_TEAM|DevelopmentTeam)(?:\[[^\]]*\])?"?\s*[:=]\s*"?[A-Z0-9]{10}\b'
    r"|[\w.+-]+@(?!example\.(?:com|org|net)\b|users\.noreply\.github\.com\b|github\.com\b|\dx\b)"
    r"[a-zA-Z][\w-]*\.[a-zA-Z][\w.]+")
RULES = [
    (r"\bimport WebKit\b|\bWKWebView\b|\bWebView\s*\(|evaluateJavaScript|callAsyncJavaScript|WKUserScript\(",
     "Plume/Utilities/Engine/", "WebKit outside Engine"),
    (r'NSSelectorFromString|Selector\(\("|forKey:\s*"_', "Plume/Utilities/Engine/PrivateWebKit.swift", "private API"),
    (r"\btry!|\bas!|\bfatalError\(|nonisolated\(unsafe\)|@unchecked Sendable", "", "unsafe operation"),
    (r'\"http://(?!localhost|127\.0\.0\.1|www\.apple\.com/DTDs/)|\bprint\(|\bNSLog\(|privacy: *\.public',
     "", "cleartext or public logging"),
    (r"NSAllowsArbitraryLoads|disable-library-validation|allow-unsigned-executable-memory|temporary-exception",
     "", "weaker protections"),
    (r"Timer\.scheduledTimer|Timer\.publish|repeatForever|asyncAfter|CVDisplayLink", "", "unbounded wakeups"),
    (r"\bObservableObject\b|@Published\b|@StateObject\b|\bNavigationView\b|\bAnyView\b", "", "legacy UI"),
    (r'XCRemoteSwiftPackageReference|^\s*"packages": *\[', "", "external package"),
]


# Who builds a path, and what that owner's evidence is. See "Choosing checks" in AgentTools/README.md.
CATALOGS = (CATALOG, "PlumeEngine/PlumeEngine.docc/")
PROSE = ("AGENTS.md", "SECURITY.md", ".gitignore", "README.md", "LICENSE", "CHANGELOG.md")
# Tools that end up in, sign or describe what people download.
SHIPPING = ("AgentTools/ReleaseSigner", "AgentTools/compile-updater", "AgentTools/release", "AgentTools/ci-build",
            "AgentTools/cloud_release.py", "AgentTools/advisory.json", "AgentTools/label_icon.py")
NATIVE = ("PlumeEngine/", "PlumeEngineHelper/", "PlumeEngineService/", "CEF/")
DECODERS = ("PlumeImageService/", "PlumeImageHelper/")
FIXTURE_PAIR = ("PlumeTests/Utilities/Fixtures/Teal.mp4", "PlumeUITests/Teal.mp4")


def owner(path):
    """The one build that a path belongs to: docs, prose, tools, lab, touch or direct (the Mac builds)."""
    if path.startswith(CATALOGS):
        return "docs"
    if path in PROSE:
        return "prose"
    if path.startswith(("AgentTools/", ".github/")):
        return "tools"
    if path.startswith("Lab/"):
        return "lab"
    if (path.startswith(("Plume/", "PlumeTests/", "PlumeUITests/")) and re.search(r"/Touch(?: Views)?/", path)
            or path.startswith(("PlumeImageHelper/", "PlumeStore")) or path.endswith("Mobile.entitlements")):
        return "touch"
    return "direct"


def scope(paths):
    owners = {path: owner(path) for path in paths}
    tested = ("PlumeTests/", "PlumeUITests/")
    runtime = [p for p, by in owners.items() if by in ("direct", "touch", "lab") and not p.startswith(tested)]

    def owned(by, items):
        return [p for p in items if owners[p] == by]

    direct, touch = owned("direct", runtime), owned("touch", runtime)
    ui = any("/Views/" in p or p.startswith(("Plume/General Views/", "PlumeUITests/", "Plume/Resources/"))
             or p.endswith(("Window.swift", "App.swift")) for p in owned("direct", paths))
    # Everything drawn on iPhone and iPad lives in these folders, whatever its file is called.
    touch_ui = any(p.startswith(("Plume/App/Touch/", "Plume/General Views/", "PlumeUITests/Touch/"))
                   for p in owned("touch", paths))
    native = any(p.startswith(NATIVE) for p in runtime)
    sensitive = native or any(
        p.startswith(("Plume/Utilities/", "Plume/App/", "Plume/Sync/", "Plume/General Views/", "Plume.xcodeproj/",
                      *DECODERS)) or p.endswith((".entitlements", ".xcconfig", ".plist")) for p in direct)
    shipping = any(p in SHIPPING for p in paths)
    return dict(runtime=bool(runtime), docs=bool(runtime) or "docs" in owners.values(), ui=ui, sensitive=sensitive,
                native=native, shipping=shipping, lab="lab" in owners.values(), touch_ui=touch_ui,
                touch=bool(touch) or any(p.startswith("PlumeTests/") for p in owned("touch", paths)),
                tests=bool(direct) or shipping or any(p.startswith("PlumeTests/") for p in owned("direct", paths)),
                tools="tools" in owners.values())


def plain(value):
    return "".join(c for c in unicodedata.normalize("NFD", value) if not unicodedata.combining(c))


# The public copyright exception matches the exact app notice and its approved locations.
APP_COPYRIGHT = "Copyright © 2026 Moisés Córdova. MIT License."


def app_notice(name, line):
    if name == "Plume.xcodeproj/project.xcproj":
        return line == f'"INFOPLIST_KEY_NSHumanReadableCopyright": "{APP_COPYRIGHT}",'
    if name == "Plume/Resources/InfoPlist.xcstrings":
        spanish = APP_COPYRIGHT.replace("MIT License.", "Licencia MIT.")
        return line in (f'"value" : "{APP_COPYRIGHT}"', f'"value" : "{spanish}"')
    return name == "AgentTools/policy.py" and line == f'APP_COPYRIGHT = "{APP_COPYRIGHT}"'


def privacy(name, data, owner=()):
    require(not PRIVATE.search(name), "Private file type in index. Review staged names.")
    if b"\0" in data[:8000]:
        require((name.startswith(("Plume/Resources/", "PlumeTests/")) or name in FIXTURE_PAIR) and
                Path(name).suffix.lower() in {".png", ".jpg", ".mp4", ".wav", ".ico", ".heic", ".webp"},
                "Unreviewed binary type in index.")
        print("Review binary provenance and metadata:", name)
        return
    for n, line in enumerate(data.decode("utf-8").splitlines(), 1):
        text = plain(line).replace("com.moisesCordova.Plume", "").casefold()
        personal = len(owner) >= 2 and all(word in text for word in (owner[0], owner[-1]))
        require(not SECRETS.search(line) and (not personal or app_notice(name, line.strip())),
                f"Possible private data at {name}:{n}. Inspect locally.")


def check_pair(src, paths):
    """The same silent clip stands in both test folders. It may only change in both, and without data of a person."""
    if not any(name in paths for name in FIXTURE_PAIR):
        return
    require(all(name in paths for name in FIXTURE_PAIR), "Change both copies of Teal.mp4 together.")
    copies = [src / name for name in FIXTURE_PAIR]
    require(all(copy.is_file() and not copy.is_symlink() for copy in copies), "Both copies of Teal.mp4 must stay.")
    first, second = (copy.read_bytes() for copy in copies)
    require(first == second and first[4:8] == b"ftyp" and len(first) <= 1 << 20, "The copies of Teal.mp4 differ or aren't a short MP4.")
    # Cameras and phones write a place, a device, an author or free text here. A generated clip has none.
    for field in (b"\xa9xyz", b"\xa9mak", b"\xa9mod", b"\xa9ART", b"\xa9cmt", b"\xa9nam", b"loci", b"com.apple.quicktime", b"XMP_", b"<x:xmpmeta"):
        require(field not in first, "Teal.mp4 holds information about where or how it was made.")


# UIKit types also arrive through SwiftUI and WebKit, so an import says little. Plume’s own names begin with UITest.
UIKIT = re.compile(r"\bimport UIKit\b|\bUI(?!Test)[A-Z][a-z]\w*")
UIKIT_REASON = re.compile(r"// plume-allow: (?=.*\b(?:UI[A-Z]\w+|SwiftUI|iOS)\b)\S.{10,}")


def check_bridge(name, text):
    """A file that uses UIKit says why above the first use. Architecture.md lists what these bridges may do."""
    explained = False
    for n, line in enumerate(text.splitlines(), 1):
        explained = explained or bool(UIKIT_REASON.search(line))
        code = re.sub(r'"(?:\\.|[^"\\])*"', "", line).split("//")[0]
        if UIKIT.search(code):
            require(explained, f"{name}:{n} — UIKit without a reason. See Architecture.md, UIKit on iPhone and iPad.")
            print(f"Review UIKit bridge at {name}:{n}")
            return


def static_checks(src, paths):
    validate_layout(src)
    check_pair(src, paths)
    author = subprocess.run(["git", "config", "--global", "user.name"], capture_output=True, text=True)
    owner = plain(author.stdout).casefold().split()
    swift = []
    for name in paths:
        path = src / name
        require(not path.is_symlink(), "Refusing a staged symlink.")
        if not path.exists():
            continue
        require(path.is_file(), "Review unexpected staged directory.")
        data = path.read_bytes()
        privacy(name, data, owner)
        if name.endswith(".swift"):
            swift.append(name)
        if name.endswith(".xcstrings"):
            json.loads(data)
        if name.startswith(CATALOG) or name.startswith(("PlumeTests/", "PlumeUITests/")):
            continue
        if not name.endswith((".swift", ".entitlements", ".plist", ".xcconfig", ".xcproj")):
            continue
        if name.endswith(".swift"):
            check_bridge(name, data.decode())
        prior = ""
        for n, line in enumerate(data.decode().splitlines(), 1):
            if not line.lstrip().startswith("//"):
                for pattern, home, issue in RULES:
                    if home and name.startswith(home):
                        continue
                    if re.search(pattern, line):
                        require(re.search(r"plume-allow: \S.{10,}", prior + line),
                                f"{name}:{n} — {issue}")
                        print(f"Review exception at {name}:{n} — {issue}")
            prior = line
    if swift:
        subprocess.run(["xcrun", "swift-format", "lint", "--strict", "--configuration", ".swift-format",
                        "--", *swift], cwd=src, check=True)
    config = (src / "Plume.xcconfig").read_text()
    for setting in ("ENABLE_ENHANCED_SECURITY", "ENABLE_POINTER_AUTHENTICATION", "ENABLE_HARDENED_RUNTIME",
                    "ENABLE_USER_SCRIPT_SANDBOXING", "SWIFT_STRICT_MEMORY_SAFETY", "SWIFT_TREAT_WARNINGS_AS_ERRORS",
                    "GCC_TREAT_WARNINGS_AS_ERRORS", "DEAD_CODE_STRIPPING"):
        require(re.findall(rf"(?m)^{setting}\s*=\s*(\S+)", config) == ["YES"], "Check " + setting)
    for path in (src / "Plume").glob("*.entitlements"):
        ent = plistlib.loads(path.read_bytes())
        # iOS puts every app in its sandbox and has no key for it. Only the iPhone and iPad files may leave it out.
        keys = ["com.apple.security.hardened-process"]
        if not path.stem.endswith("Mobile"):
            keys.append("com.apple.security.app-sandbox")
        for key in keys:
            require(ent.get(key) is True, f"Missing {key}")
