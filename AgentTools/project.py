"""Shared Git snapshots and local evidence. No agent SDK or third-party packages."""
import contextlib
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


def identity():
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


def build(src, destination, log, *args):
    # Isolate automation from both the installed browser and interactive Debug sessions.
    env = os.environ.copy()
    packages = []
    # SwiftPM generates separate projects. Apply the signing ABI to the whole build, including dependencies.
    if (src / "PackageBuild.xcconfig").is_file():
        lock = src / "Plume.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
        require(lock.is_file(), "Missing reviewed Swift package revisions.")
        env["XCODE_XCCONFIG_FILE"] = str(src / "PackageBuild.xcconfig")
        # Keep the Git cache separate from other worktrees and stale revisions of this graph.
        cache = private_dir() / "packages" / fingerprint(lock)
        packages = ["-onlyUsePackageVersionsFromResolvedFile", "-skipPackageUpdates",
                    "-scmProvider", "system", "-packageCachePath", str(cache)]
    run(["xcodebuild", "-project", "Plume.xcodeproj", "-scheme", "Plume", "-configuration", "Debug",
         "-destination", "platform=macOS,arch=arm64e", "-derivedDataPath", str(destination),
         "PLUME_BUNDLE_SUFFIX=.maintenance.debug", "ONLY_ACTIVE_ARCH=YES",
         "OTHER_DOCC_FLAGS=--warnings-as-errors", *packages, *args], log, src, env=env)
