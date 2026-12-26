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
    (r"\bimport UIKit\b", "", "UIKit"),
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


def scope(paths):
    docs = any(p.startswith(CATALOG) for p in paths)
    runtime = [p for p in paths if not p.startswith((CATALOG, "AgentTools/", "PlumeTests/", "PlumeUITests/"))
               and p not in ("AGENTS.md", ".gitignore", "README.md", "LICENSE", "CHANGELOG.md")]
    ui = any("/Views/" in p or p.startswith(("Plume/General Views/", "PlumeUITests/", "Plume/Resources/"))
             or p.endswith(("Window.swift", "App.swift")) for p in paths)
    sensitive = any(p.startswith(("Plume/Utilities/", "Plume/App/", "Plume/Sync/", "Plume/General Views/",
                                  "Plume.xcodeproj/")) or p.endswith((".entitlements", ".xcconfig", ".plist"))
                    for p in runtime)
    return dict(runtime=bool(runtime), docs=bool(runtime) or docs, ui=ui, sensitive=sensitive,
                tests=bool(runtime) or any(p.startswith("PlumeTests/") for p in paths),
                tools=any(p.startswith("AgentTools/") for p in paths))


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
        require(name.startswith(("Plume/Resources/", "PlumeTests/")) and
                Path(name).suffix.lower() in {".png", ".jpg", ".mp4", ".wav", ".ico", ".heic", ".webp"},
                "Unreviewed binary type in index.")
        print("Review binary provenance and metadata:", name)
        return
    for n, line in enumerate(data.decode("utf-8").splitlines(), 1):
        text = plain(line).replace("com.moisesCordova.Plume", "").casefold()
        personal = len(owner) >= 2 and all(word in text for word in (owner[0], owner[-1]))
        require(not SECRETS.search(line) and (not personal or app_notice(name, line.strip())),
                f"Possible private data at {name}:{n}. Inspect locally.")


def static_checks(src, paths):
    validate_layout(src)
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
