#!/usr/bin/python3 -I
"""Install, check or remove Plume's Chromium runtime.

The runtime is the prebuilt CEF framework and the extensions Plume ships with the Chromium engine.
Every download is pinned in PlumeEngine/Runtime.json by size and SHA-256 (and SHA-1 where the
publisher lists one). Nothing is unpacked before every hash matches. The framework and its libraries
are signed with the engine's team for library validation. Installed files are read-only.
The Embed Chromium Runtime build phase copies the framework into the engine app inside PlumeEngine.xpc.
The scheme's ensure command checks the layout against PlumeEngine/Runtime.xcfilelist. Only an explicit
install can rewrite that list. The engine verifies each extension's tree digest before loading it.

    PlumeEngine/runtime.py install [--identity SHA1] [--release]
    PlumeEngine/runtime.py check
    PlumeEngine/runtime.py ensure   # Plume scheme, install a missing personal development runtime
    PlumeEngine/runtime.py audit    # check upstream and vendored files without installing
    PlumeEngine/runtime.py remove
    PlumeEngine/runtime.py tree DIRECTORY     # prints an extension's tree digest

Runs with the system Python and its standard library only. Downloads use /usr/bin/curl over HTTPS
with the system trust store.
"""

import hashlib
import unicodedata
import json
import os
import re
import shutil
import stat
import subprocess
import sys
import tarfile
import tempfile
import zipfile
from pathlib import Path, PurePosixPath

REPOSITORY = Path(__file__).resolve().parents[1]
MANIFEST = REPOSITORY / "PlumeEngine" / "Runtime.json"
FILE_LIST = REPOSITORY / "PlumeEngine" / "Runtime.xcfilelist"
EMBEDDED = "$(TARGET_BUILD_DIR)/$(CONTENTS_FOLDER_PATH)/Frameworks"
HEADER = REPOSITORY / "CEF" / "include" / "cef_version.h"
ENGINE_DATA = Path.home() / "Library" / "Application Support" / "Plume Engine"
RUNTIME = ENGINE_DATA / "Runtime"
FRAMEWORK = "Chromium Embedded Framework.framework"
SKIPPED_IN_TREE = "_metadata"  # Chromium writes its rule indexes here when it loads an extension.


def fail(message):
    print(f"runtime: {message}", file=sys.stderr)
    sys.exit(1)


def manifest():
    data = json.loads(MANIFEST.read_text())
    header = HEADER.read_text()
    found = re.search(r'#define CEF_VERSION "([^"]+)"', header)
    if not found or found.group(1) != data["cef"]["version"]:
        fail("Runtime.json and the vendored CEF headers name different versions")
    return data


def download(url, destination, size):
    if not url.startswith("https://"):
        fail(f"refusing a download that isn't HTTPS: {url}")
    subprocess.run(
        ["/usr/bin/curl", "-q", "--fail", "--silent", "--show-error", "--location", "--proto", "=https",
         "--max-redirs", "3", "--max-time", "300", "--proto-redir", "=https", "--tlsv1.2", "--retry", "3", "--retry-all-errors", "--max-filesize", str(size),
         "--output", str(destination), url],
        check=True)


def digest(path, algorithm):
    value = hashlib.new(algorithm)
    with open(path, "rb") as stream:
        for block in iter(lambda: stream.read(1 << 20), b""):
            value.update(block)
    return value.hexdigest()


def verify(path, entry):
    if path.stat().st_size != entry["bytes"]:
        fail(f"{path.name}: expected {entry['bytes']} bytes, got {path.stat().st_size}")
    if not re.fullmatch(r"[0-9a-f]{64}", entry.get("sha256", "")):
        fail("missing or malformed SHA-256 pin")
    for algorithm in ("sha256", "sha1"):
        if algorithm in entry and digest(path, algorithm) != entry[algorithm]:
            fail(f"{path.name}: {algorithm} doesn't match the pinned value")


def safe_member(name):
    path = PurePosixPath(name)
    return (bool(path.parts) and not path.is_absolute() and ".." not in path.parts and "\\" not in name
            and name.rstrip("/") == path.as_posix() and len(name.encode()) <= 1024
            and all(ord(c) >= 32 and ord(c) != 127 for c in name))


def bounded_members(entries, *, expanded):
    """Reject ambiguous APFS names and excessively large inputs before writing any runtime bytes."""
    names = set()
    for item in entries:
        archive = isinstance(item, tarfile.TarInfo)
        name, size = (item.name, item.size) if archive else (item.filename, item.file_size)
        normalized = unicodedata.normalize("NFD", name.rstrip("/")).casefold()
        if len(names) >= 65536 or normalized in names or not safe_member(name):
            fail("duplicate or unsafe archive member")
        names.add(normalized)
        if size < 0 or size > min(expanded, 768 << 20):
            fail("archive exceeds expanded size limit")
        expanded -= size
        yield item


def tree(directory):
    """SHA-256 over every file's relative path and SHA-256, sorted, skipping Chromium's _metadata cache.

    Matches main.mm, which checks the same digest before the engine loads an extension.
    """
    if directory.is_symlink() or not directory.is_dir():
        fail("missing or linked extension directory")
    lines = []
    for root, folders, files in os.walk(directory):
        if any((Path(root) / folder).is_symlink() for folder in folders):
            fail("linked extension subdirectory")
        relative_root = Path(root).relative_to(directory)
        if relative_root == Path("."):
            folders[:] = [folder for folder in folders if folder != SKIPPED_IN_TREE]
        folders.sort()
        for name in sorted(files):
            path = Path(root) / name
            if path.is_symlink() or not path.is_file():
                fail(f"unexpected entry in extension: {path}")
            relative = (relative_root / name).as_posix()
            lines.append(f"{relative}\0{digest(path, 'sha256')}\n")
    lines.sort()
    return hashlib.sha256("".join(lines).encode()).hexdigest()


def remove_tree(folder):
    def writable(function, path, _):
        os.chmod(path, stat.S_IRWXU)
        function(path)
    for root, folders, files in os.walk(folder):
        for name in files:
            (Path(root) / name).chmod(stat.S_IRUSR | stat.S_IWUSR)
    shutil.rmtree(folder, onerror=writable)


def read_only(folder):
    for root, folders, files in os.walk(folder):
        for name in files:
            path = Path(root) / name
            path.chmod(path.stat().st_mode & ~(stat.S_IWUSR | stat.S_IWGRP | stat.S_IWOTH))


def team():
    local = REPOSITORY / "Local.xcconfig"
    if local.exists():
        found = re.search(r"^\s*DEVELOPMENT_TEAM\s*=\s*([A-Z0-9]{10})\s*$", local.read_text(), re.MULTILINE)
        if found:
            return found.group(1)
    fail("no DEVELOPMENT_TEAM in Local.xcconfig; pass --identity")


def identity_for(team_id):
    """The keychain's Apple Development identity for `team_id`, as a SHA-1."""
    listing = subprocess.run(["/usr/bin/security", "find-identity", "-v", "-p", "codesigning"],
                             check=True, capture_output=True, text=True).stdout
    for line in listing.splitlines():
        found = re.match(r'\s*\d+\)\s+([0-9A-F]{40})\s+"(Apple Development: .*)"$', line)
        if not found:
            continue
        pem = subprocess.run(["/usr/bin/security", "find-certificate", "-a", "-Z", "-p", "-c", found.group(2)],
                             check=True, capture_output=True, text=True).stdout
        for block in pem.split("SHA-1 hash: ")[1:]:
            if not block.startswith(found.group(1)):
                continue
            certificate = block[block.index("-----BEGIN"):]
            subject = subprocess.run(["/usr/bin/openssl", "x509", "-noout", "-subject"], input=certificate,
                                     check=True, capture_output=True, text=True).stdout
            if f"OU={team_id}" in subject.replace(" = ", "="):
                return found.group(1)
    fail(f"no Apple Development identity for team {team_id} in the keychain")


def sign(framework, identity, release):
    """Signs the libraries, then the framework, with the Hardened Runtime and, for releases, a timestamp."""
    common = ["/usr/bin/codesign", "--force", "--sign", identity, "--options", "runtime",
              "--timestamp" if release else "--timestamp=none"]
    for library in sorted((framework / "Libraries").glob("*.dylib")):
        subprocess.run(common + [str(library)], check=True, capture_output=True)
    subprocess.run(common + [str(framework)], check=True, capture_output=True)
    verify_signature(framework)


def verify_signature(framework):
    for library in sorted((framework / "Libraries").glob("*.dylib")):
        subprocess.run(["/usr/bin/codesign", "--verify", "--strict", str(library)], check=True)
    subprocess.run(["/usr/bin/codesign", "--verify", "--strict", str(framework)], check=True)


def file_list(framework):
    """Every folder and file the build step writes, in the order it creates them."""
    lines = [EMBEDDED, f"{EMBEDDED}/{FRAMEWORK}"]
    for root, folders, files in os.walk(framework):
        folders.sort()
        relative = Path(root).relative_to(framework)
        for name in folders + sorted(files):
            lines.append(f"{EMBEDDED}/{FRAMEWORK}/{(relative / name).as_posix().removeprefix('./')}")
    return "\n".join(lines) + "\n"


def verify_sources(archive, cef):
    """Check every vendored source against the verified archive, allowing two EOF cleanups."""
    root = REPOSITORY / "CEF"
    remaining = {p.relative_to(root).as_posix() for p in root.rglob("*") if p.is_file()}
    prefix = cef["file"].removesuffix(".tar.xz") + "/"
    with tarfile.open(archive, "r:xz") as bundle:
        for member in bounded_members(bundle, expanded=2 << 30):
            name = member.name.removeprefix(prefix)
            if not member.name.startswith(prefix) or name not in remaining:
                continue
            if not member.isfile() or member.size > (16 << 20) or (root / name).is_symlink():
                fail(f"unexpected source type: {name}")
            original = bundle.extractfile(member).read()
            if name in ("libcef_dll/wrapper/libcef_dll_dylib.cc", "libcef_dll/wrapper/libcef_dll_wrapper.cc"):
                original = original.rstrip(b"\n") + b"\n"
            if (root / name).read_bytes() != original:
                fail(f"vendored file differs from CEF: {name}")
            remaining.remove(name)
    if remaining:
        fail("files missing from the verified CEF archive: " + ", ".join(sorted(remaining)))


def audit():
    """Read-only upstream check. Pins change only through a separately reviewed commit."""
    data = manifest()
    cef = data["cef"]
    with tempfile.TemporaryDirectory(prefix="plume-audit-") as scratch:
        folder = Path(scratch)
        index = folder / "index.json"
        download("https://cef-builds.spotifycdn.com/index.json", index, 64 << 20)
        sys.path.insert(0, str(REPOSITORY / "AgentTools"))
        import chromium  # The same tracked-branch selection as the automatic update, never list order.
        try:
            if chromium.candidate(json.loads(index.read_bytes()), cef, chromium.track(data)) is not None:
                fail("review the newer CEF build on the tracked branch before changing pins")
        except (KeyError, TypeError, ValueError) as error:
            fail(f"CEF index check failed: {error}")
        for entry in [cef, *data["extensions"]]:
            package = folder / "package"
            download(entry["url"], package, entry["bytes"])
            verify(package, entry)
            if entry is cef:
                verify_sources(package, cef)


def install(identity, release, *, fresh=False):
    data = manifest()
    cef = data["cef"]
    target = RUNTIME / cef["version"]
    identity = identity or identity_for(team())
    RUNTIME.mkdir(parents=True, exist_ok=True)
    os.chmod(ENGINE_DATA, 0o700)
    with tempfile.TemporaryDirectory(prefix="plume-runtime-") as scratch:
        scratch = Path(scratch)
        archive = scratch / "download" / "cef.tar.xz"
        archive.parent.mkdir()
        print(f"Downloading CEF {cef['version']}")
        download(cef["url"], archive, cef["bytes"])
        verify(archive, cef)
        verify_sources(archive, cef)

        staging = Path(tempfile.mkdtemp(prefix=".staging-", dir=RUNTIME))
        try:
            prefix = cef["file"].removesuffix(".tar.xz") + "/Release/" + FRAMEWORK
            with tarfile.open(archive, "r:xz") as bundle:
                for member in bounded_members(bundle, expanded=2 << 30):
                    if not (member.name == prefix or member.name.startswith(prefix + "/")):
                        continue
                    if not safe_member(member.name) or not (member.isfile() or member.isdir()):
                        fail(f"unsafe entry in the CEF archive: {member.name}")
                    destination = staging / member.name[len(prefix) - len(FRAMEWORK):]
                    if member.isdir():
                        destination.mkdir(parents=True, exist_ok=True)
                        continue
                    destination.parent.mkdir(parents=True, exist_ok=True)
                    with bundle.extractfile(member) as source, open(destination, "xb") as output:
                        shutil.copyfileobj(source, output)
                    os.chmod(destination, 0o755 if member.mode & stat.S_IXUSR else 0o644)
            framework = staging / FRAMEWORK
            if not (framework / "Chromium Embedded Framework").is_file():
                fail("the archive has no framework")
            print("Signing the framework with your team")
            sign(framework, identity, release)
            read_only(framework)

            for extension in data["extensions"]:
                package = scratch / "download" / f"{extension['name']}.zip"
                print(f"Downloading {extension['name']} {extension['version']}")
                download(extension["url"], package, extension["bytes"])
                verify(package, extension)
                folder = staging / "Extensions" / extension["name"]
                folder.mkdir(parents=True)
                with zipfile.ZipFile(package) as bundle:
                    for member in bounded_members(bundle.infolist(), expanded=256 << 20):
                        mode = member.external_attr >> 16
                        if member.flag_bits & 1 or stat.S_IFMT(mode) not in (0, stat.S_IFREG, stat.S_IFDIR):
                            fail(f"unsafe entry in {extension['name']}: {member.filename}")
                        if PurePosixPath(member.filename).parts[0] == SKIPPED_IN_TREE:
                            fail(f"{extension['name']} ships a {SKIPPED_IN_TREE} folder")
                    bundle.extractall(folder)
                if tree(folder) != extension["tree"]:
                    fail(f"{extension['name']}: unpacked files don't match the pinned tree digest")
                read_only(folder)

            if fresh:
                if target.exists() or target.is_symlink():
                    fail("another installation is present")
                if file_list(framework) != FILE_LIST.read_text():
                    fail("unexpected framework layout, review Runtime.xcfilelist")
            elif target.exists():
                remove_tree(target)
            staging.rename(target)
        finally:
            if staging.exists():
                remove_tree(staging)
    listing = file_list(target / FRAMEWORK)
    if not fresh and (not FILE_LIST.exists() or FILE_LIST.read_text() != listing):
        FILE_LIST.write_text(listing)
        print(f"Updated {FILE_LIST.relative_to(REPOSITORY)}. Commit it with the runtime change.")
    print(f"Installed {target}")


def check():
    data = manifest()
    target = RUNTIME / data["cef"]["version"]
    framework = target / FRAMEWORK
    if not framework.exists():
        fail(f"not installed: {target}")
    verify_signature(framework)
    if not FILE_LIST.exists() or FILE_LIST.read_text() != file_list(framework):
        fail("PlumeEngine/Runtime.xcfilelist doesn't list the installed framework; run install")
    for extension in data["extensions"]:
        if tree(target / "Extensions" / extension["name"]) != extension["tree"]:
            fail(f"{extension['name']} was changed after it was installed")
    print(f"Runtime {data['cef']['version']} is installed and intact")


def ensure():
    """Build pre-action for a trusted checkout. Never repair or overwrite an existing install silently."""
    data = manifest()
    version = data["cef"]["version"]
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+\+g[0-9a-f]{7,12}\+chromium-[0-9]+(?:\.[0-9]+){3}", version):
        fail("invalid CEF version")
    target = RUNTIME / version
    if not (REPOSITORY / "Local.xcconfig").exists():
        if os.environ.get("GITHUB_ACTIONS") == "true":
            # The hosted runner has already installed a pinned build with explicit signing.
            check()
            return
        fail("set your personal DEVELOPMENT_TEAM in Local.xcconfig before building")
    personal = team()
    if os.environ.get("DEVELOPMENT_TEAM", personal) != personal:
        fail("Xcode signing team differs from Local.xcconfig")
    if any(path.is_symlink() for path in (ENGINE_DATA, RUNTIME, target, target / FRAMEWORK)):
        fail("refusing a linked runtime location")
    if not target.exists():
        install(None, False, fresh=True)
    check()
    requirement = f"anchor apple generic and certificate leaf[subject.OU] = \"{personal}\""
    subprocess.run(["/usr/bin/codesign", "--verify", "--strict", "-R=" + requirement,
                    str(target / FRAMEWORK)], check=True)


def remove():
    if RUNTIME.exists():
        remove_tree(RUNTIME)
    print("Removed the Chromium runtime. Profiles are kept.")


def main(arguments):
    if not arguments:
        fail(__doc__)
    command, rest = arguments[0], arguments[1:]
    if command == "install":
        identity = None
        release = "--release" in rest
        rest = [argument for argument in rest if argument != "--release"]
        if rest[:1] == ["--identity"] and len(rest) == 2 and re.fullmatch(r"[0-9A-F]{40}", rest[1]):
            identity = rest[1]
        elif rest:
            fail("usage: runtime.py install [--identity SHA1] [--release]")
        install(identity, release)
    elif command == "ensure" and not rest:
        try:
            ensure()
        except (OSError, subprocess.CalledProcessError):
            fail("Chromium setup failed. Check the network, pinned files and personal signing identity.")
    elif command == "audit":
        audit()
    elif command == "check":
        check()
    elif command == "remove":
        remove()
    elif command == "tree" and len(rest) == 1:
        print(tree(Path(rest[0])))
    else:
        fail(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
