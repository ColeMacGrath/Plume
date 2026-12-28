"""Validate the staged tree in a temporary source directory, including test selection."""
import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time

from project import build, changed, identity, output, read, require, run, save, snapshot
from policy import scope, static_checks
from store import check_store


def selected(unit, ui, impact):
    require(unit or not impact["tests"], "Choose affected unit suites with --unit.")
    require(ui or not impact["ui"], "Choose affected interface suites with --ui.")
    if impact["sensitive"]:
        require(len(set(s.split("/")[0] for s in unit)) >= 2 or "*" in unit,
                "Shared or sensitive change. Cover at least two relevant unit suites.")
    if impact["sensitive"] and "*" not in unit and "ProtectionTests" not in unit:
        unit = [*unit, "ProtectionTests"]
    choices = []
    for target, items in [("PlumeTests", unit), ("PlumeUITests", ui)]:
        for name in items:
            require(name == "*" or re.fullmatch(r"[A-Za-z0-9_]+(?:/[^/\n]+)?", name), "Invalid test selector.")
            choices.append(target if name == "*" else f"{target}/{name}")
    return choices


def results(summary, tests, choices):
    require(summary.get("result") == "Passed" and summary.get("passedTests", 0) > 0
            and summary.get("skippedTests") == 0 and summary.get("failedTests") == 0, "Empty or incomplete run.")
    found = set()

    def visit(node, bundle=None):
        if node.get("nodeType", "").lower().endswith("test bundle"):
            bundle = node["name"]
        if bundle and node.get("nodeType") == "Test Case" and node.get("result") == "Passed":
            name = node["nodeIdentifier"]
            found.update([bundle, bundle + "/" + name.split("/")[0], bundle + "/" + name])
        for child in node.get("children", []):
            visit(child, bundle)
    for node in tests["testNodes"]:
        visit(node)
    missing = set(choices) - found
    require(not missing, "No passing tests for " + ", ".join(sorted(missing)))
    return summary["passedTests"]


def check(folder, unit, ui):
    start = time.monotonic()
    (folder / "verified.json").unlink(missing_ok=True)
    (folder / "checks.json").unlink(missing_ok=True)
    stamp = identity()
    paths = changed()
    require(paths, "Stage the intended paths first.")
    impact = scope(paths)
    choices = selected(unit, ui, impact)
    subprocess.run(["git", "diff", "--cached", "--check"], check=True)
    artifacts = Path(tempfile.mkdtemp(dir=folder, prefix="checks-"))
    print("Private results:", artifacts, flush=True)
    count = 0
    with snapshot(stamp["tree"]) as src:
        static_checks(src, paths)
        if impact["tools"]:
            run([sys.executable, "-IB", "AgentTools/test_tools.py"], artifacts / "tools.log", src)
        derived = src.parent / "derived"
        if choices:
            xc = artifacts / "tests.xcresult"
            build(src, derived, artifacts / "test.log", "test", *["-only-testing:" + c for c in choices],
                  "-resultBundlePath", str(xc))

            def get(kind):
                return json.loads(output("xcrun", "xcresulttool", "get", "test-results", kind, "--path", str(xc)))
            count = results(get("summary"), get("tests"), choices)
        if impact["docs"]:
            build(src, derived, artifacts / "documentation.log", "docbuild")
            for product in ("Plume Debug", "Plume Engine"):
                catalog = derived / "Build/Products/Debug" / (product + ".doccarchive")
                require((catalog / "metadata.json").is_file(), f"{product} documentation archive missing.")
        if impact["runtime"]:
            check_store(src, src.parent / "store", artifacts)
    require(stamp == identity(), "Inputs changed. Repeat checks.")
    elapsed = round(time.monotonic() - start, 2)
    save(folder / "checks.json", dict(stamp=stamp, impact=impact, tests=choices, passed=count,
                                      seconds=elapsed, results=artifacts.name))
    print(f"Checks passed in {elapsed}s. {count} Xcode tests passed. Review the exact staged diff.")
