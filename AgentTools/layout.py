"""Flow boundaries and minimum test coverage in a staged source snapshot."""
import re
from pathlib import Path


def flows(src):
    text = (src / "Plume/Documentation.docc/Essentials/FolderStructure.md").read_text()
    return re.findall(r"(?m)^\| `([A-Z]\w+)` \|", text.split("### The flows", 1)[-1].split("\n### ", 1)[0])


def misplaced(src, rel):
    """Why this code file is in the wrong folder, or None. The order is described in FolderStructure.md."""
    parts, stem = Path(rel).parts, Path(rel).stem
    top, p = parts[0], parts[1:]
    settings = Path(rel).suffix in (".xcconfig", ".entitlements", ".plist")
    if rel in ("PlumeImageService/Decoder.swift", "PlumeImageService/Service.swift", "PlumeImageHelper/ImageHelperExtension.swift"):
        return None
    if top == "PlumeUITests" and p:
        flow = stem.removesuffix("UITests")
        ok = len(p) == 1 and (flow == stem or flow in (*flows(src), "App"))
        # The touch interface isn't a flow. Its tests are only for iPhone and iPad.
        ok = ok or len(p) == 2 and p[0] == "Touch" and stem.startswith("Touch")
        return None if ok else "UI tests sit directly in PlumeUITests, named <Flow>UITests.swift, or in Touch, named Touch…"
    if top == "Lab":
        root = rel in ("Lab/LabApp.swift", "Lab/LabView.swift", "Lab/Lab.entitlements")
        preview = len(p) == 2 and p[0] in ("Shelf", "Surfaces") and p[1].endswith(".swift")
        return None if root or preview else "Lab is limited to its app entry point and offline Shelf and Surfaces previews"
    if top == "Plume.xcodeproj" or (settings and len(parts) <= 2):
        return None
    if top == "PlumeTests" and p:
        ok = len(p) == 1 or p[0] in (*flows(src), "App", "General Views", "Utilities")
        return None if ok else "tests mirror the app: PlumeTests/<Flow>/"
    if top != "Plume" or len(p) < 2:
        return "code lives in a folder inside Plume/: App, General Views, Utilities or a flow"
    if ("Fakes" in p[:-1]) != stem.startswith("Fake") and "Fixtures" not in p:
        return "fakes are named Fake… and live in a Fakes folder, and nothing else does"
    if p[0] in ("Resources", "Utilities"):
        return None
    if p[0] in ("App", "General Views"):
        # Only iPhone and iPad compile Touch. In App it holds one folder per part of the interface.
        if p[1] == "Touch" and len(p) <= (4 if p[0] == "App" else 3):
            return None
        return None if len(p) == 2 else f"{p[0]} has no folders inside, except Touch for iPhone and iPad"
    if p[0] not in flows(src):
        return f"'{p[0]}' is not a flow or a shared folder. New flows need maintainer approval and an entry in FolderStructure.md"
    kind, inside = p[1], p[2:]
    if kind == "Models" and (len(inside) == 1 or len(inside) == 2 and inside[0] in ("Data", "Services", "Fakes")):
        return None
    if kind == "Fixtures" and inside:
        return None
    if kind == "Views" and len(inside) == 2 and inside[0] == "Sub Views":
        return None
    if kind == "Views" and len(inside) == 1:
        if stem == p[0] + "View" or stem.endswith(("Root", "Window", "Sheet", "Overlay", "Commands")):
            return None
        return f"only {p[0]}View.swift and root views sit directly in Views. This goes in {p[0]}/Views/Sub Views/"
    return f"inside a flow use {p[0]}/Models (Data, Services, Fakes) or {p[0]}/Views (Sub Views)"


VIEW = re.compile(r"(?m)^(?:(?:private|fileprivate) )?struct (\w+)(?:<[^{]*?>)?\s*:\s*([^{]*?)\{")


def order_problems(src, files):
    out = []
    for f in files:
        why = misplaced(src, f)
        if why:
            out.append(f"{f}: {why}")
        elif f.startswith(("Plume/", "Lab/")) and f.endswith(".swift"):
            views = [m.group(1) for m in VIEW.finditer((src / f).read_text(errors="replace"))
                     if re.search(r"\bView\b", m.group(2))]
            if views and "/Models/" in f:
                out.append(f"{f}: views don't belong in Models: {', '.join(views)}")
            elif len(views) > 1:
                out.append(f"{f}: one view per file, this has {', '.join(views)}")
            elif views and views[0] != Path(f).stem:
                out.append(f"{f}: name the file after its view, {views[0]}")
    return out


def missing_tests(src, files):
    """Features without unit tests, and screens without UI tests. Whether a test is any good is the reviewer's job."""
    out = []

    def has(prefix, *words):
        return any(all(w in (src / f).read_text(errors="replace") for w in words)
                   for f in files if f.startswith(prefix) and f.endswith(".swift"))
    for area in (*flows(src), "Utilities"):
        logic = f"Plume/{area}/" + ("Models/" if area != "Utilities" else "")
        if any(f.startswith(logic) and f.endswith(".swift") and "/Fakes/" not in f for f in files) \
                and not has(f"PlumeTests/{area}/", "@Test"):
            out.append(f"{area} has code but no unit tests in PlumeTests/{area}/")
        root = re.compile(rf"Plume/{area}/Views/\w+(?<!Commands)\.swift$")
        if any(root.match(f) for f in files) and not has(f"PlumeUITests/{area}UITests.swift", "@Test", "performAccessibilityAudit"):
            out.append(f"{area} has a screen, so it needs PlumeUITests/{area}UITests.swift, with performAccessibilityAudit")
    return out


def validate_layout(src):
    files = [str(f.relative_to(src)) for f in src.rglob("*.swift")]
    problems = order_problems(src, files) + missing_tests(src, files)
    if problems:
        raise ValueError("\n".join(problems))
