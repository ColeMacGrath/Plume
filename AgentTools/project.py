"""Shared Git snapshots and local evidence. No agent SDK or third-party packages."""
import contextlib
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile


def require(ok, message):
    if not ok:
        raise ValueError(message)


def output(*args, **kwargs):
    return subprocess.check_output(args, **kwargs).decode().strip()


def git(*args):
    return output("git", *args)


def files(*args):
    data = subprocess.check_output(["git", *args, "-z"])
    return [os.fsdecode(item) for item in data.split(b"\0") if item]


def changed():
    return files("diff", "--cached", "--no-renames", "--name-only", "HEAD")


def fingerprint(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def toolchain():
    local = Path("Local.xcconfig")
    return [output("xcodebuild", "-version"), output("xcrun", "--sdk", "macosx", "--show-sdk-version"),
            fingerprint(local) if local.is_file() else None]


RUNNER = ("AgentTools/plume", "AgentTools/hooks", ":(glob)AgentTools/*.py", "PlumeEngine/runtime.py")


def runner_differences():
    """Tool files whose working copy isn't the staged one. These files decide what a check asks for."""
    listed = [["git", "diff", "--name-only", "-z", "--", *RUNNER],
              ["git", "ls-files", "--others", "-z", "--", *RUNNER]]
    return sorted({os.fsdecode(item) for command in listed
                   for item in subprocess.check_output(command).split(b"\0") if item})


def identity():
    """What a result belongs to. The tree names the exact tools too, because the ones running must be the staged ones."""
    different = runner_differences()
    require(not different, "The maintenance tools that are running differ from the staged ones: "
            + ", ".join(different[:6]) + ". Stage them, or move the edits aside, then repeat.")
    return dict(base=git("rev-parse", "HEAD"), tree=git("write-tree"), sdk=toolchain())


def save(path, data):
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(data, indent=2) + "\n")
    tmp.replace(path)


def read(path):
    require(path.is_file(), f"Missing {path.name}. See AgentTools/plume status.")
    return json.loads(path.read_text())


def private_dir():
    root = Path(git("rev-parse", "--absolute-git-dir")) / "plume-maintenance"
    root.mkdir(mode=0o700, exist_ok=True)
    return root


def session():
    root = private_dir()
    name = read(root / "active.json")
    require(isinstance(name, str) and re.fullmatch(r"[a-z0-9][a-z0-9-]{0,63}", name), "Invalid task name.")
    folder = root / name
    require(read(folder / "base.json") == git("rev-parse", "HEAD"), "HEAD changed. Start a new task.")
    return folder


@contextlib.contextmanager
def alone(suffix):
    """Hold an app identity for one run. Other checkouts of this person would share its data, keys and engine."""
    path = Path(tempfile.gettempdir()) / f"plume-{suffix}.lock"
    lock = os.open(path, os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW | os.O_CLOEXEC, 0o600)
    try:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise ValueError(f"Another check or recording uses the .{suffix} app. Wait until it ends, "
                             "because a second one would change both results.") from None
        yield
    finally:
        os.close(lock)


@contextlib.contextmanager
def snapshot(tree):
    """Materialize only Git blobs using a disposable index. Never touch the real worktree."""
    require(not any(line.startswith(("120000 ", "160000 ")) for line in git("ls-tree", "-r", tree).splitlines()),
            "Review links and submodules before using this workflow.")
    with tempfile.TemporaryDirectory(prefix="plume-snapshot-") as tmp:
        path = Path(tmp) / "source"
        path.mkdir()
        env = dict(os.environ, GIT_INDEX_FILE=str(Path(tmp) / "index"))
        subprocess.run(["git", "read-tree", tree], env=env, check=True)
        subprocess.run(["git", "checkout-index", "--all", "--prefix=" + str(path) + os.sep], env=env, check=True)
        local = Path("Local.xcconfig")
        if local.is_file():
            require(not (path / local).exists() and not (path / local).is_symlink(), "Tracked signing file.")
            shutil.copyfile(local, path / local)
        yield path


def run(args, log, cwd=None, *, env=None):
    print("Running", args[0], "→", log.name, flush=True)
    with log.open("wb") as stream:
        result = subprocess.run(args, cwd=cwd, env=env, stdout=stream, stderr=subprocess.STDOUT)
    require(result.returncode == 0, f"Failed. Inspect the private log {log}.")


def require_native(src):
    """Refuse Swift package dependencies before Xcode can resolve them."""
    project = src / "Plume.xcodeproj"
    lock = project / "project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
    require(not (src / "PackageBuild.xcconfig").exists() and not lock.exists()
            and not re.search(r'"(?:packages|package-product-members)"\s*:',
                              (project / "project.xcproj").read_text()),
            "Unexpected Swift package configuration. Review dependencies before building.")


def clean(log):
    """Refuse a build whose log holds a warning, whichever phase it came from."""
    with log.open(errors="replace") as stream:
        require(not any(re.search(r"(^|\s)warning:", line, re.I) for line in stream), f"Warnings. Inspect {log}.")


def build(src, destination, log, *args):
    # Isolate automation from both the installed browser and interactive Debug sessions.
    require_native(src)
    suffix = next((arg.partition("=.")[2] for arg in args if arg.startswith("PLUME_BUNDLE_SUFFIX=.")), "maintenance.debug")
    with alone(suffix):
        run(["xcodebuild", "-project", "Plume.xcodeproj", "-scheme", "Plume", "-configuration", "Debug",
             "-destination", "platform=macOS,arch=arm64e", "-derivedDataPath", str(destination),
             "PLUME_BUNDLE_SUFFIX=.maintenance.debug", "ONLY_ACTIVE_ARCH=YES",
             "OTHER_DOCC_FLAGS=--warnings-as-errors", *args], log, src)


def build_scheme(src, scheme, platform, destination, log, *args):
    """Another scheme of the same project. A simulator is its own separate place, so it needs no other identifier."""
    require_native(src)
    run(["xcodebuild", "-project", "Plume.xcodeproj", "-scheme", scheme, "-configuration", "Debug",
         "-destination", platform, "-derivedDataPath", str(destination), *args], log, src)
