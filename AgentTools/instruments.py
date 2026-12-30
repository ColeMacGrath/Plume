"""Compare identical offline workloads in two isolated, optimized Debug builds."""
import os
from pathlib import Path
import plistlib
import signal
import subprocess
import tempfile
import time
import uuid
import xml.etree.ElementTree as XML

from project import alone, build, git, identity, read, require, run, save, snapshot

FIXTURES = ("native", "start", "sidebar", "article", "video", "sync")
TEMPLATES = ("Time Profiler", "App Launch", "Animation Hitches", "SwiftUI", "Allocations", "Leaks")


def record(command, template, seconds, path, log):
    """Record exactly the process started here, by number.

    Launching by path fails when other checkouts registered an app with the same name.
    The process waits for the recorder, so its launch is measured too.
    """
    print("Running", "xctrace", "→", log.name, flush=True)
    started = "plume.recording." + uuid.uuid4().hex
    quiet = dict(stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    children = []
    try:
        with log.open("wb") as stream:
            app = subprocess.Popen(command, **quiet)
            children.append(app)
            os.kill(app.pid, signal.SIGSTOP)
            signaled = subprocess.Popen(["notifyutil", "-1", started], **quiet)
            children.append(signaled)
            recorder = subprocess.Popen(
                ["xcrun", "xctrace", "record", "--no-prompt", "--template", template, "--output", str(path),
                 "--time-limit", f"{seconds}s", "--notify-tracing-started", started, "--attach", str(app.pid)],
                stdin=subprocess.DEVNULL, stdout=stream, stderr=subprocess.STDOUT)
            children.append(recorder)
            deadline = time.monotonic() + 60
            while signaled.poll() is None and recorder.poll() is None and time.monotonic() < deadline:
                time.sleep(0.01)
            require(signaled.poll() == 0, f"The recording did not start. Inspect the private log {log}.")
            os.kill(app.pid, signal.SIGCONT)
            code = recorder.wait(timeout=seconds + 300)
        require(code == 0, f"Failed. Inspect the private log {log}.")
        require(app.poll() is None, "Plume quit during the recording.")
    finally:
        for child in reversed(children):
            if child.poll() is None:
                child.kill()
            child.wait()


def readable(trace, template, seconds):
    """Check that a recording still holds what its summary says, and return its length and table of contents."""
    require((trace / "run.trace").is_dir() and any((trace / "run.trace").iterdir()) and (trace / "toc.xml").is_file(),
            f"Retained evidence unavailable: the recording in {trace.name} is gone or empty. Repeat the profile.")
    try:
        root = XML.parse(trace / "toc.xml")
        duration = float(root.findtext(".//duration", "0"))
    except (XML.ParseError, ValueError):
        raise ValueError(f"Retained evidence unavailable: the contents of {trace.name} can't be read.") from None
    require(root.find(".//target/process[@name='Plume Debug']") is not None, "Unexpected profile target.")
    require(root.findtext(".//template-name") == template and root.find(".//table") is not None
            and duration >= seconds * 0.8, "Recording missing, short or empty. Inspect the trace.")
    return duration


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
        with alone("maintenance.debug"):
            record([str(binary), "-ApplePersistenceIgnoreState", "YES", "-uitest-" + fixture, "YES"],
                   template, seconds, path, trace / "record.log")
        export = ["xcrun", "xctrace", "export", "--input", str(path)]
        toc = trace / "toc.xml"
        run(export + ["--toc", "--output", str(toc)], trace / "export.log")
        duration = readable(trace, template, seconds)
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
