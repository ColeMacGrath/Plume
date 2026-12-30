"""Validate the staged tree in a temporary source directory, including test selection."""
import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time

from project import (build, build_scheme, changed, clean, fingerprint, identity, output, read, require, run, save,
                     snapshot)
from policy import scope, static_checks
from store import check_store


def selected(unit, ui, impact, store_unit=(), store_ui=(), device=None):
    """The tests to run, by the scheme that owns the change: the direct Mac app and the App Store app."""
    require(unit or not impact["tests"], "Choose affected unit suites with --unit.")
    require(ui or not impact["ui"], "Choose affected interface suites with --ui.")
    # The direct Mac app doesn't contain the touch interface, so its tests can't prove anything about it.
    require(store_unit or not impact["touch"], "Touch change. Choose App Store unit suites with --store-unit.")
    require(any(s == "*" or s.startswith("Touch") for s in store_ui) or not impact["touch_ui"],
            "Touch interface change. Choose a Touch suite with --store-ui.")
    require(bool(device) == bool(store_unit or store_ui),
            "Name the simulator with --device, for example 'iPhone Air', together with --store-unit or --store-ui.")
    require(not device or re.fullmatch(r"[A-Za-z0-9 ()-]+", device), "Invalid simulator name.")
    if impact["sensitive"]:
        require(len(set(s.split("/")[0] for s in unit)) >= 2 or "*" in unit,
                "Shared or sensitive change. Cover at least two relevant unit suites.")
    needed = [name for name, reason in (("ProtectionTests", "sensitive"), ("ChromiumTests", "native"),
                                        ("UpdateTests", "shipping")) if impact[reason]]
    unit = [*unit, *(name for name in needed if "*" not in unit and name not in unit)]
    direct, store = [], []
    for choices, target, items in ((direct, "PlumeTests", unit), (direct, "PlumeUITests", ui),
                                   (store, "PlumeStoreTests", store_unit), (store, "PlumeStoreUITests", store_ui)):
        for name in items:
            require(name == "*" or re.fullmatch(r"[A-Za-z0-9_]+(?:/[^/\n]+)?", name), "Invalid test selector.")
            choices.append(target if name == "*" else f"{target}/{name}")
    return direct, store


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


def report(bundle):
    """The two small reports of a result bundle."""
    return [json.loads(output("xcrun", "xcresulttool", "get", "test-results", kind, "--path", str(bundle)))
            for kind in ("summary", "tests")]


def retain(artifacts, name, choices):
    """Count a run's tests and keep a small summary, so the evidence can be recognized later without the large bundle."""
    bundle = artifacts / (name + ".xcresult")
    summary, tests = report(bundle)
    count = results(summary, tests, choices)
    save(artifacts / (name + ".json"), dict(choices=choices, passed=count, bundle=fingerprint(bundle / "Info.plist")))
    return count


def available(folder, checks):
    """Whether what a check recorded can still be read. Never reads the large bundles themselves."""
    artifacts = folder / checks["results"]
    kept = {}
    for name in checks["runs"]:
        summary, info = artifacts / (name + ".json"), artifacts / (name + ".xcresult") / "Info.plist"
        require(summary.is_file() and info.is_file() and read(summary)["bundle"] == fingerprint(info),
                f"Retained evidence unavailable: the results of {name} are gone or replaced. Repeat the check.")
        kept[name] = fingerprint(summary)
    return kept


def check(folder, unit, ui, store_unit=(), store_ui=(), device=None):
    start = time.monotonic()
    (folder / "verified.json").unlink(missing_ok=True)
    (folder / "checks.json").unlink(missing_ok=True)
    stamp = identity()
    paths = changed()
    require(paths, "Stage the intended paths first.")
    impact = scope(paths)
    direct, store = selected(unit, ui, impact, store_unit, store_ui, device)
    subprocess.run(["git", "diff", "--cached", "--check"], check=True)
    artifacts = Path(tempfile.mkdtemp(dir=folder, prefix="checks-"))
    print("Private results:", artifacts, flush=True)
    count, runs = 0, []
    with snapshot(stamp["tree"]) as src:
        static_checks(src, paths)
        if impact["tools"]:
            for suite in sorted((src / "AgentTools").glob("test_*.py")):
                log = artifacts / (suite.stem + ".log")
                run([sys.executable, "-IB", "AgentTools/" + suite.name], log, src)
                clean(log)
        derived = src.parent / "derived"
        if direct:
            build(src, derived, artifacts / "test.log", "test", *["-only-testing:" + c for c in direct],
                  "-resultBundlePath", str(artifacts / "tests.xcresult"))
            clean(artifacts / "test.log")
            count += retain(artifacts, "tests", direct)
            runs.append("tests")
        if store:
            build_scheme(src, "Plume App Store", f"platform=iOS Simulator,name={device}", src.parent / "touch",
                         artifacts / "store-tests.log", "test", *["-only-testing:" + c for c in store],
                         "-resultBundlePath", str(artifacts / "store-tests.xcresult"))
            clean(artifacts / "store-tests.log")
            count += retain(artifacts, "store-tests", store)
            runs.append("store-tests")
        if impact["lab"]:
            build_scheme(src, "Lab", "platform=macOS,arch=arm64e", src.parent / "lab", artifacts / "lab.log", "build")
            clean(artifacts / "lab.log")
        if impact["docs"]:
            build(src, derived, artifacts / "documentation.log", "docbuild")
            clean(artifacts / "documentation.log")
            for product in ("Plume Debug", "Plume Engine"):
                catalog = derived / "Build/Products/Debug" / (product + ".doccarchive")
                require((catalog / "metadata.json").is_file(), f"{product} documentation archive missing.")
        if impact["runtime"]:
            check_store(src, src.parent / "store", artifacts)
    require(stamp == identity(), "Inputs changed. Repeat checks.")
    elapsed = round(time.monotonic() - start, 2)
    save(folder / "checks.json", dict(stamp=stamp, impact=impact, tests=[*direct, *store], device=device, passed=count,
                                      seconds=elapsed, results=artifacts.name, runs=runs))
    print(f"Checks passed in {elapsed}s. {count} Xcode tests passed. Review the exact staged diff.")
