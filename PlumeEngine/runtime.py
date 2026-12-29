#!/usr/bin/python3 -I
"""Install, check or remove Plume's Chromium runtime.

The runtime is the prebuilt CEF framework. The download contains no browser extensions. Plume’s own small one, in
PlumeEngine/Preview.bundle, comes with the source.
The download is pinned in PlumeEngine/Runtime.json by size and SHA-256 (and SHA-1 where the
publisher lists one). Nothing is unpacked before every hash matches. The framework and its libraries
are signed with the engine's team for library validation. Installed files are read-only.
The Embed Chromium Runtime build phase copies the framework into the engine app inside PlumeEngine.xpc.
The scheme's ensure command checks the layout against PlumeEngine/Runtime.xcfilelist. Only an explicit
install can rewrite that list. It also writes a missing Local.xcconfig, adds full Release signing there when this
Mac has a provisioning profile for the browser, and once a week it looks for a newer
reviewed pin on the main branch. That check never stops a build and never changes a tracked file.

    PlumeEngine/runtime.py install [--identity SHA1] [--release]
    PlumeEngine/runtime.py check
    PlumeEngine/runtime.py ensure   # Plume scheme, install a missing personal development runtime
    PlumeEngine/runtime.py audit    # check upstream and vendored files without installing
    PlumeEngine/runtime.py list     # installed versions, their disk use and which one this checkout needs
    PlumeEngine/runtime.py remove
    PlumeEngine/runtime.py tree DIRECTORY     # prints a folder's digest, for Preview.bundle

Runs with the system Python and its standard library only. Downloads use /usr/bin/curl over HTTPS
with the system trust store.
"""

import contextlib
import fcntl
import hashlib
import unicodedata
import json
import lzma
import os
import plistlib
import re
import shutil
import signal
import stat
import subprocess
import sys
import tarfile
import tempfile
import time
from datetime import datetime, timezone
from pathlib import Path, PurePosixPath

REPOSITORY = Path(__file__).resolve().parents[1]
MANIFEST = REPOSITORY / "PlumeEngine" / "Runtime.json"
FILE_LIST = REPOSITORY / "PlumeEngine" / "Runtime.xcfilelist"
EMBEDDED = "$(TARGET_BUILD_DIR)/$(CONTENTS_FOLDER_PATH)/Frameworks"
HEADER = REPOSITORY / "CEF" / "include" / "cef_version.h"
ENGINE_DATA = Path.home() / "Library" / "Application Support" / "Plume Engine"
RUNTIME = ENGINE_DATA / "Runtime"
FRAMEWORK = "Chromium Embedded Framework.framework"
VERSION = r"[0-9]+\.[0-9]+\.[0-9]+\+g[0-9a-f]{7,12}\+chromium-[0-9]+(?:\.[0-9]+){3}"
PUBLISHER = "https://cef-builds.spotifycdn.com/"
REVIEWED = "https://raw.githubusercontent.com/ColeMacGrath/Plume/main/PlumeEngine/Runtime.json"
DAY = 24 * 60 * 60
BUNDLE = "com.moisesCordova.Plume"
RELEASE_SIGNING = """// This Mac has Plume's development profile, so the direct Mac app's Release uses its app identifier and iCloud
// container. The App Store target needs profiles of its own and stays as it was. See SyncFlow.md.
PLUME_DIRECT_CLOUD[config=Release] = YES
"""
RECORD = "Installed.json"  # Beside the framework: which reviewed archive it came from.
SKIPPED_IN_TREE = "_metadata"  # Chromium writes its rule indexes here when it loads an extension.


class Failure(SystemExit):
    """An error already printed for the build log, which a dialog can repeat."""

    def __init__(self, message):
        super().__init__(1)
        self.message = message


def fail(message):
    print(f"runtime: {message}", file=sys.stderr)
    raise Failure(message)


def dialog(text, *options):
    """Start a native dialog without waiting for it. The text is an argument, never part of the script."""
    script = ["on run argv", f'display dialog (item 1 of argv) with title "Plume" {" ".join(options)}', "end run"]
    command = ["/usr/bin/osascript"]
    for line in script:
        command += ["-e", line]
    return subprocess.Popen(command + [text], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                            stderr=subprocess.DEVNULL, text=True, start_new_session=True)


def ask(text, agree, refuse, seconds):
    """Return the chosen button, "" when time runs out, or None when there is no screen or the person cancels."""
    question = dialog(text, f'buttons {{"{refuse}", "{agree}"}} default button "{agree}"',
                      f"with icon note giving up after {seconds}")
    try:
        answer, _ = question.communicate(timeout=seconds + 30)
    except subprocess.TimeoutExpired:
        question.kill()
        return None
    if question.returncode != 0:
        return None
    found = re.match(r"button returned:(.*?), gave up:(true|false)", answer)
    return found.group(1) if found else None


@contextlib.contextmanager
def progress(text):
    """Show what the build is waiting for. Hiding the dialog doesn't stop the work."""
    notice = dialog(text, 'buttons {"Hide"} default button "Hide" with icon note giving up after 3600')
    try:
        yield
    finally:
        notice.terminate()
        notice.communicate()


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
         "--max-redirs", "3", "--connect-timeout", "20", "--speed-limit", "1024", "--speed-time", "60",
         "--max-time", "3600", "--proto-redir", "=https", "--tlsv1.2", "--retry", "3", "--retry-all-errors", "--max-filesize", str(size),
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


class Bounded:
    """Reads unpacked bytes up to a total. An archive's own headers can claim or hide any size."""

    def __init__(self, stream, limit):
        self.stream, self.left = stream, limit

    def read(self, size=-1):
        block = self.stream.read(self.left + 1 if size < 0 else min(size, self.left + 1))
        self.left -= len(block)
        if self.left < 0:
            fail("archive exceeds expanded size limit")
        return block


@contextlib.contextmanager
def unpack(archive, limit=2 << 30):
    """Open an XZ tar in one pass, counting every unpacked byte. Read each member before asking for the next."""
    with lzma.open(archive) as stream, tarfile.open(fileobj=Bounded(stream, limit), mode="r|") as bundle:
        yield bundle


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

    Matches TreeDigest in Extensions.mm. main.mm checks the same digest before the engine loads Preview.bundle.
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


def identities():
    """Every valid Apple Development identity in the keychain, as pairs of SHA-1 and team."""
    found_identities = []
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
            unit = re.search(r"\bOU=([A-Z0-9]{10})\b", subject.replace(" = ", "="))
            if unit:
                found_identities.append((found.group(1), unit.group(1)))
    return found_identities


def identity_for(team_id):
    """The keychain's Apple Development identity for `team_id`, as a SHA-1."""
    for identity, unit in identities():
        if unit == team_id:
            return identity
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


def verify_sources(archive, cef, *, newer=False):
    """Check every vendored source against the verified archive, allowing two EOF cleanups.

    A newer reviewed build differs in its version header alone. Anything else needs a new checkout first.
    """
    root = REPOSITORY / "CEF"
    remaining = {p.relative_to(root).as_posix() for p in root.rglob("*") if p.is_file()}
    prefix = cef["file"].removesuffix(".tar.xz") + "/"
    with unpack(archive) as bundle:
        for member in bounded_members(bundle, expanded=2 << 30):
            name = member.name.removeprefix(prefix)
            if not member.name.startswith(prefix) or name not in remaining:
                continue
            if not member.isfile() or member.size > (16 << 20) or (root / name).is_symlink():
                fail(f"unexpected source type: {name}")
            original = bundle.extractfile(member).read()
            if name in ("libcef_dll/wrapper/libcef_dll_dylib.cc", "libcef_dll/wrapper/libcef_dll_wrapper.cc"):
                original = original.rstrip(b"\n") + b"\n"
            if (root / name).read_bytes() != original and not (newer and name == "include/cef_version.h"):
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
        package = folder / "package"
        download(cef["url"], package, cef["bytes"])
        verify(package, cef)
        verify_sources(package, cef)


@contextlib.contextmanager
def writing():
    """Let one command at a time change the installed versions. Every checkout on this Mac shares them."""
    RUNTIME.mkdir(parents=True, exist_ok=True)
    os.chmod(ENGINE_DATA, 0o700)
    lock = os.open(RUNTIME / ".lock", os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW | os.O_CLOEXEC, 0o600)
    try:
        fcntl.flock(lock, fcntl.LOCK_EX)
        recover()
        yield
    finally:
        os.close(lock)


def recover():
    """Put back a version that was set aside when its replacement never arrived, and drop the ones that are done."""
    for kept in RUNTIME.glob(".previous-*"):
        target = RUNTIME / kept.name.removeprefix(".previous-")
        if kept.is_symlink() or not re.fullmatch(VERSION, target.name):
            continue
        if target.exists():
            remove_tree(kept)
        else:
            kept.rename(target)


def promote(staging, target):
    """Replace an installed version. Until the new one is in place, the old one can always come back."""
    kept = RUNTIME / (".previous-" + target.name)
    if target.exists():
        target.rename(kept)
    try:
        staging.rename(target)
    except OSError:
        if kept.exists():
            kept.rename(target)
        raise
    if kept.exists():
        remove_tree(kept)


def size(folder):
    """The bytes a folder takes on disk."""
    return sum((Path(root) / name).lstat().st_blocks * 512 for root, _, files in os.walk(folder) for name in files)


def installed():
    """Every installed version and its disk use."""
    if not RUNTIME.is_dir():
        return []
    return [(path.name, size(path)) for path in sorted(RUNTIME.iterdir())
            if re.fullmatch(VERSION, path.name) and path.is_dir() and not path.is_symlink()]


def report():
    """Say what is installed. Nothing is ever removed for space, because another checkout may still build with it."""
    needed, versions = manifest()["cef"]["version"], installed()
    for version, used in versions:
        note = ", needed by this checkout" if version == needed else ""
        print(f"{version}: {round(used / 1_000_000)} MB{note}")
    print(f"{len(versions)} installed, {round(sum(used for _, used in versions) / 1_000_000)} MB in total, "
          f"{round(shutil.disk_usage(RUNTIME if RUNTIME.is_dir() else Path.home()).free / 1_000_000)} MB free")


def require_space(cef, *folders):
    """Stop before a download that can't fit. The archive, its unpacked framework and some room for the system."""
    needed = cef["bytes"] * 6
    for folder in folders:
        free = shutil.disk_usage(folder).free
        if free < needed:
            fail(f"Chromium needs about {round(needed / 1_000_000)} MB of free space and this Mac has "
                 f"{round(free / 1_000_000)} MB. PlumeEngine/runtime.py list shows the installed versions")


def install(identity, release, *, fresh=False, newer=None):
    with writing():
        install_alone(identity, release, fresh=fresh, newer=newer)


def install_alone(identity, release, *, fresh, newer):
    data = newer or manifest()
    cef = data["cef"]
    target = RUNTIME / cef["version"]
    if fresh and target.is_dir() and not target.is_symlink():
        print("Another build has just installed this version")  # The caller still checks it.
        return
    identity = identity or identity_for(team())
    require_space(cef, RUNTIME, tempfile.gettempdir())
    # A build that was killed can't clean up. Unpacking takes about a minute, so an old folder is abandoned.
    for leftover in RUNTIME.glob(".staging-*"):
        if not leftover.is_symlink() and time.time() - leftover.stat().st_mtime > 60 * 60:
            remove_tree(leftover)
    with tempfile.TemporaryDirectory(prefix="plume-runtime-") as scratch:
        scratch = Path(scratch)
        archive = scratch / "download" / "cef.tar.xz"
        archive.parent.mkdir()
        print(f"Downloading CEF {cef['version']}")
        download(cef["url"], archive, cef["bytes"])
        verify(archive, cef)
        verify_sources(archive, cef, newer=newer is not None)

        staging = Path(tempfile.mkdtemp(prefix=".staging-", dir=RUNTIME))
        try:
            prefix = cef["file"].removesuffix(".tar.xz") + "/Release/" + FRAMEWORK
            with unpack(archive) as bundle:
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
            (staging / RECORD).write_text(json.dumps({"version": cef["version"], "sha256": cef["sha256"]}) + "\n")
            read_only(staging)

            if fresh:
                if target.exists() or target.is_symlink():
                    fail("another installation is present")
                if file_list(framework) != FILE_LIST.read_text():
                    fail("unexpected framework layout, review Runtime.xcfilelist")
            promote(staging, target)
        finally:
            if staging.exists():
                remove_tree(staging)
    listing = file_list(target / FRAMEWORK)
    if not fresh and (not FILE_LIST.exists() or FILE_LIST.read_text() != listing):
        FILE_LIST.write_text(listing)
        print(f"Updated {FILE_LIST.relative_to(REPOSITORY)}. Commit it with the runtime change.")
    print(f"Installed {target}")


def check_record(target, cef):
    """Refuse a copy that came from another archive than the reviewed one, for example before a corrected pin."""
    record = target / RECORD
    if not record.exists() and not record.is_symlink():
        # Copies from before this record. Their version, signature and layout are still checked.
        print("This Chromium was installed without a note of its archive. Run PlumeEngine/runtime.py install to add it.")
        return
    try:
        came = None if record.is_symlink() else json.loads(record.read_text())
    except (OSError, ValueError):
        came = None
    if came != {"version": cef["version"], "sha256": cef["sha256"]}:
        fail("the installed Chromium came from another archive than the reviewed one. Run PlumeEngine/runtime.py install")


def check():
    data = manifest()
    target = RUNTIME / data["cef"]["version"]
    framework = target / FRAMEWORK
    if not framework.exists():
        fail(f"not installed: {target}")
    check_record(target, data["cef"])
    verify_signature(framework)
    if not FILE_LIST.exists() or FILE_LIST.read_text() != file_list(framework):
        fail("PlumeEngine/Runtime.xcfilelist doesn't list the installed framework; run install")
    print(f"Runtime {data['cef']['version']} is installed and intact")


def ensure():
    """Build pre-action for a trusted checkout. Never repair or overwrite an existing install silently."""
    data = manifest()
    version = data["cef"]["version"]
    if not re.fullmatch(VERSION, version):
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


def prepare_signing():
    """Write a missing Local.xcconfig from the team chosen in Xcode, or the keychain's only one after a yes."""
    local = REPOSITORY / "Local.xcconfig"
    if local.exists() or local.is_symlink() or os.environ.get("GITHUB_ACTIONS") == "true":
        return
    chosen = os.environ.get("DEVELOPMENT_TEAM", "")
    if not re.fullmatch(r"[A-Z0-9]{10}", chosen):
        teams = sorted({unit for _, unit in identities()})
        if not teams:
            fail("this Mac has no Apple Development certificate. In Xcode, open Settings, Accounts, add your Apple "
                 "Account, choose Manage Certificates and add Apple Development. Then press Run again")
        if len(teams) > 1:
            fail("this Mac has certificates for several teams. Choose your personal team for the Plume target under "
                 "Signing & Capabilities, then press Run again")
        chosen = teams[0]
        if ask(f"Plume needs your team to sign this build. Use {chosen}, the only team with a certificate on this "
               "Mac? It is saved in Local.xcconfig, which Git ignores.", "Use This Team", "Cancel", 120) \
                != "Use This Team":
            fail("no signing team was chosen. Create Local.xcconfig with your DEVELOPMENT_TEAM, or press Run again")
    identity_for(chosen)
    with open(local, "x") as output:
        output.write(f"// Personal signing for this Mac. Git ignores this file.\nDEVELOPMENT_TEAM = {chosen}\n")
    print("Saved your signing team in Local.xcconfig")


def device():
    """This Mac's identifier in development profiles."""
    reply = subprocess.run(["/usr/sbin/system_profiler", "-json", "SPHardwareDataType"], check=True, capture_output=True)
    return json.loads(reply.stdout)["SPHardwareDataType"][0]["provisioning_UDID"]


def fits(profile, team_id, bundle):
    """Whether a profile is a current Mac development one that allows Plume's identifier, iCloud and its messages."""
    grants = profile["Entitlements"]
    services = grants["com.apple.developer.icloud-services"]
    return ("OSX" in profile["Platform"] and not profile.get("ProvisionsAllDevices")
            and bool(profile["ProvisionedDevices"])  # Only development profiles name their devices.
            and profile["ExpirationDate"].replace(tzinfo=timezone.utc) > datetime.now(timezone.utc)
            and grants["com.apple.application-identifier"] == f"{team_id}.{bundle}"
            and f"iCloud.{BUNDLE}" in grants["com.apple.developer.icloud-container-identifiers"]
            and (services == "*" or "CloudKit" in services)
            and grants["com.apple.developer.aps-environment"] == "development")


def provisioned(team_id, bundle):
    """Whether Xcode has a development profile that this Mac can really sign with. Xcode still decides when it builds."""
    folders = [Path.home() / "Library/Developer/Xcode/UserData/Provisioning Profiles",
               Path.home() / "Library/MobileDevice/Provisioning Profiles"]
    for path in sorted(path for folder in folders for path in folder.glob("*.provisionprofile")):
        reply = subprocess.run(["/usr/bin/security", "cms", "-D", "-i", str(path)], capture_output=True)
        try:
            profile = plistlib.loads(reply.stdout)
            if not fits(profile, team_id, bundle):
                continue
            # The slower questions come last: a listed certificate with its key here, and this very Mac.
            listed = {hashlib.sha1(bytes(item)).hexdigest().upper() for item in profile["DeveloperCertificates"]}
            if (any(unit == team_id and identity in listed for identity, unit in identities())
                    and device() in profile["ProvisionedDevices"]):
                return True
        except (plistlib.InvalidFileException, ValueError, LookupError, TypeError, AttributeError, OSError,
                subprocess.SubprocessError):
            continue  # An unreadable or unrelated profile proves nothing.
    return False


def prepare_release():
    """Give local Release builds the browser's app identifier when this Mac can sign for it.

    Without the identifier, macOS keeps such a build from the key to its own data and never hands it an app's sign-in.
    Nobody else can sign with it, so the project's default stays without it. A choice already in the file wins.
    """
    local = REPOSITORY / "Local.xcconfig"
    if os.environ.get("GITHUB_ACTIONS") == "true" or local.is_symlink() or not local.is_file():
        return
    text = local.read_text()
    if re.search(r"^\s*(PLUME_ENTITLEMENTS|PLUME_DIRECT_CLOUD|PLUME_BUNDLE_ID)\b", text, re.MULTILINE) or not provisioned(team(), BUNDLE):
        return
    with open(local, "a") as output:
        output.write(("" if text.endswith("\n") else "\n") + RELEASE_SIGNING)
    print("Release builds of the direct Mac app now use Plume's app identifier and iCloud container")


def order(version):
    """The numbers that order two CEF builds, without the commit."""
    return tuple(int(part) for part in re.findall(r"[0-9]+", re.sub(r"\+g[0-9a-f]+", "", version)))


def reviewed(current):
    """The newer pin on the main branch, or None. Only the publisher's own archive on the same track counts."""
    reply = subprocess.run(
        ["/usr/bin/curl", "-q", "--fail", "--silent", "--proto", "=https", "--tlsv1.2", "--connect-timeout", "4",
         "--max-time", "8", "--max-filesize", "65536", REVIEWED], check=True, capture_output=True).stdout
    data = json.loads(reply)
    cef = data["cef"]
    version, size = cef["version"], cef["bytes"]
    if not re.fullmatch(VERSION, version) or type(size) is not int or not 0 < size <= 512 << 20:
        raise ValueError("malformed pin")
    file = f"cef_binary_{version}_macosarm64_minimal.tar.xz"
    if cef["file"] != file or cef["url"] != PUBLISHER + file.replace("+", "%2B"):
        raise ValueError("unexpected archive")
    if data["cef_track"] != current["cef_track"] or order(version) <= order(current["cef"]["version"]):
        return None
    return {"cef": {key: cef[key] for key in ("version", "file", "url", "bytes", "sha256")}}


def look_for_update():
    """Once a week, offer the build that main already reviewed. Never stop or change the current build."""
    stamp = RUNTIME / ".last-check"
    if os.environ.get("GITHUB_ACTIONS") == "true" or stamp.is_symlink():
        return
    if stamp.exists() and 0 <= time.time() - stamp.stat().st_mtime < 7 * DAY:
        return
    # Without an answer, look again tomorrow. Only a finished check waits a week.
    stamp.touch()
    os.utime(stamp, (time.time() - 6 * DAY,) * 2)
    data = reviewed(manifest())
    if data is None:
        os.utime(stamp)
        print("Chromium is the newest reviewed version")
        return
    version = data["cef"]["version"]
    target = RUNTIME / version
    if not target.exists() and not target.is_symlink():
        size = round(data["cef"]["bytes"] / 1_000_000)
        answer = ask(f"A newer reviewed Chromium is ready: {version}. Download {size} MB now? This build keeps its "
                     "current version. The download starts by itself in 30 seconds.", "Download", "Not Now", 30)
        if answer not in ("Download", ""):
            os.utime(stamp)
            return
        with progress(f"Downloading Chromium {version}. Your build continues when it finishes."):
            install(None, False, fresh=True, newer=data)
    os.utime(stamp)
    dialog(f"Chromium {version} is ready. Pull the latest main to build with it.",
           'buttons {"OK"} default button "OK" with icon note giving up after 60')


def build():
    """Prepare a checkout for Run: signing, the pinned runtime, then the weekly look for a newer one."""
    # Stopping the build in Xcode ends this script. Exit normally, so partial files and dialogs go too.
    for stop in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP):
        signal.signal(stop, lambda *_: sys.exit(1))
    try:
        prepare_signing()
        prepare_release()
        data = manifest()
        hosted = os.environ.get("GITHUB_ACTIONS") == "true"
        if hosted or (RUNTIME / data["cef"]["version"]).exists():
            ensure()
        else:
            size = round(data["cef"]["bytes"] / 1_000_000)
            with progress(f"Downloading and checking Chromium ({size} MB) for the first build of this version. "
                          "Xcode continues by itself when it finishes."):
                ensure()
    except (OSError, subprocess.CalledProcessError, Failure) as error:
        message = getattr(error, "message", None) or \
            "Chromium setup failed. Check the network, pinned files and personal signing identity."
        if os.environ.get("GITHUB_ACTIONS") != "true":
            dialog(f"Plume can’t build yet: {message}.".replace("..", "."),
                   'buttons {"OK"} default button "OK" with icon caution giving up after 300')
        if isinstance(error, Failure):
            raise
        fail(message)
    try:
        look_for_update()
    except (OSError, subprocess.SubprocessError, Failure, ValueError, KeyError, TypeError):
        print("Couldn't check for a newer Chromium. Building with the installed one.")


def remove():
    if RUNTIME.exists():
        with writing():  # Waits for an installation that is still running.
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
        build()
    elif command == "audit":
        audit()
    elif command == "check":
        check()
    elif command == "list" and not rest:
        report()
    elif command == "remove":
        remove()
    elif command == "tree" and len(rest) == 1:
        print(tree(Path(rest[0])))
    else:
        fail(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
