"""Compare identical offline workloads in two isolated, optimized Debug builds."""
from pathlib import Path
import plistlib
import tempfile
import xml.etree.ElementTree as XML

from project import build, git, identity, read, require, run, save, snapshot

FIXTURES = ("native", "start", "sidebar", "article", "video", "sync")
TEMPLATES = ("Time Profiler", "App Launch", "Animation Hitches", "SwiftUI", "Allocations", "Leaks")


def profile(folder, side, fixture, template, seconds):
    require(3 <= seconds <= 120, "Use a recording of 3 to 120 seconds.")
    stamp = identity()
    revision = git("rev-parse", "HEAD^{tree}") if side == "before" else stamp["tree"]
    recipe = [stamp["base"], stamp["sdk"], fixture, template, seconds]
    if side == "after":
        require(stamp["tree"] != read(folder / "before.json")["tree"], "Stage the app change first.")
        require(recipe == read(folder / "before.json")["recipe"], "Match the baseline settings.")
    (folder / "verified.json").unlink(missing_ok=True)
    (folder / "after.json").unlink(missing_ok=True)
    target = folder / (side + ".json")
    target.unlink(missing_ok=True)
    trace = Path(tempfile.mkdtemp(dir=folder, prefix=side + "-"))
    with snapshot(revision) as src:
        build(src, src.parent / "build", trace / "build.log", "SWIFT_OPTIMIZATION_LEVEL=-O", "build")
        app = src.parent / "build/Build/Products/Debug/Plume Debug.app/Contents"
        info = plistlib.loads((app / "Info.plist").read_bytes())
        require(info["CFBundleIdentifier"].endswith(".maintenance.debug"), "Unexpected profile identity.")
        binary = app / "MacOS/Plume Debug"
        path = trace / "run.trace"
        print(f"Recording {template}, {fixture}, {seconds}s. Use only offline fixtures.", flush=True)
        run(["xcrun", "xctrace", "record", "--no-prompt", "--template", template, "--output", str(path),
             "--time-limit", f"{seconds}s", "--launch", "--", str(binary),
             "-ApplePersistenceIgnoreState", "YES", "-uitest-" + fixture, "YES"], trace / "record.log")
        export = ["xcrun", "xctrace", "export", "--input", str(path)]
        toc = trace / "toc.xml"
        run(export + ["--toc", "--output", str(toc)], trace / "export.log")
        root = XML.parse(toc)
        duration = float(root.findtext(".//duration", "0"))
        require(root.find(".//target/process[@name='Plume Debug']") is not None, "Unexpected profile target.")
        require(root.findtext(".//template-name") == template and root.find(".//table") is not None
                and duration >= seconds * 0.8, "Recording missing, short or empty. Inspect the trace.")
        result = dict(recipe=recipe, tree=revision,
                      trace=trace.name, duration=duration, executableBytes=binary.stat().st_size)
        if template == "Time Profiler":
            samples = trace / "samples.xml"
            run(export + ["--xpath", '/trace-toc/run[@number="1"]/data/table[@schema="time-profile"]',
                          "--output", str(samples)], trace / "samples.log")
            result["samples"] = sum(1 for _, row in XML.iterparse(samples) if row.tag == "row")
            require(result["samples"], "Time Profiler captured no samples.")
            samples.unlink()
    require(stamp == identity(), "The index or toolchain changed during profiling.")
    save(target, result)
    print(side, path, f"{duration:.2f}s,", result["executableBytes"], "executable bytes,",
          result.get("samples", "see trace for"), "samples")
