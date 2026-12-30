"""Offline checks for stable CEF resolution and Xcode setup."""
from datetime import datetime
import hashlib
import io
import json
import plistlib
import re
from pathlib import Path
import subprocess
import sys
import tarfile
import tempfile
import threading
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import automatic_cef as auto
from automatic_cef import runtime


class PreviewBundle(unittest.TestCase):
    def test_engine_pins_the_reviewed_scripts(self):
        # The engine loads no script at all when this digest is out of date, without any message.
        folder = Path(__file__).resolve().parent.parent / "PlumeEngine"
        self.assertIn(f'"{runtime.tree(folder / "Preview.bundle")}"', (folder / "main.mm").read_text())


class AutomaticEngine(unittest.TestCase):
    def setUp(self):
        self.team = "A" * 10
        self.pin = runtime.manifest()["cef"]
        self.version = self.pin["version"]
        self.tag = "refs/tags/" + self.version.split("-")[-1]
        self.commit = self.pin["cef_commit"]
        self.before = dict(self.pin, cef_commit="1" * 40)
        self.responses = [
            json.dumps({"sha": self.commit, "commit": {"verification": {"verified": True}}}),
            json.dumps({"status": "ahead", "merge_base_commit": {"sha": self.commit}}),
            json.dumps({"status": "ahead", "merge_base_commit": {"sha": self.before["cef_commit"]}}),
            "'chromium_checkout': '" + self.tag + "',",
            ")]}'\n" + json.dumps({"commit": self.pin["chromium_commit"]}),
        ]

    def test_source_binding(self):
        calls = []

        def get(url):
            calls.append(url)
            return self.responses[len(calls) - 1]

        pins = auto.sources(self.version, get, self.before)
        self.assertEqual(pins["chromium_commit"], self.pin["chromium_commit"])
        self.assertEqual(pins["cef_commit"], self.commit)
        self.assertIn(self.tag, calls[-1])
        self.assertIn(self.before["cef_commit"] + "..." + self.commit, calls[2])
        for index, bad in enumerate([self.responses[0].replace("true", "false"),
                                     self.responses[1].replace("ahead", "diverged"),
                                     self.responses[2].replace("ahead", "diverged"),
                                     self.responses[3] + "\n" + self.responses[3], ")]}'\n{\"commit\":\"x\"}"]):
            replies = self.responses.copy()
            replies[index] = bad
            with self.subTest(index=index), self.assertRaises(ValueError):
                auto.sources(self.version, lambda _: replies.pop(0), self.before)

    def test_source_must_follow_the_pin(self):
        """A forged index can raise the version number, but not the history of the source."""
        for status, base in [("identical", self.before["cef_commit"]), ("behind", self.commit), ("ahead", "2" * 40)]:
            replies = self.responses.copy()
            replies[2] = json.dumps({"status": status, "merge_base_commit": {"sha": base}})
            with self.subTest(status=status), self.assertRaisesRegex(ValueError, "does not follow"):
                auto.sources(self.version, lambda _: replies.pop(0), self.before)

    def test_archive_size_stays_close_to_the_pin(self):
        size = self.pin["bytes"]
        auto.plausible(size + size // 10, size)
        for odd in (1024, size // 2, size * 2):
            with self.assertRaises(ValueError):
                auto.plausible(odd, size)

    def test_unpacking_counts_every_byte(self):
        """The limit holds for headers too, which can claim a size of their own."""
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "archive"
            with tarfile.open(path, "w:xz") as bundle:
                for name in ("a", "b"):
                    member = tarfile.TarInfo(name)
                    member.size = 1 << 20
                    bundle.addfile(member, io.BytesIO(bytes(1 << 20)))
            with runtime.unpack(path) as bundle:
                names = [(m.name, len(bundle.extractfile(m).read())) for m in runtime.bounded_members(bundle, expanded=2 << 20)]
            self.assertEqual(names, [("a", 1 << 20), ("b", 1 << 20)])
            with self.assertRaises(SystemExit), runtime.unpack(path, 1 << 20) as bundle:
                list(bundle)
            with tarfile.open(path, "w:xz", format=tarfile.PAX_FORMAT, pax_headers={"comment": "x" * (2 << 20)}):
                pass
            with self.assertRaises(SystemExit), runtime.unpack(path, 1 << 20) as bundle:
                list(bundle)

    def test_version_template_is_data_only(self):
        original = runtime.HEADER.read_text()
        number, = re.findall(r"^#define CEF_COMMIT_NUMBER ([0-9]+)$", original, re.M)
        self.assertEqual(auto.header(original, self.pin, number), original)
        for invalid in ["0", "123\n#include", "2 3", "-1"]:
            with self.assertRaises(ValueError):
                auto.header(original, self.pin, invalid)
        with self.assertRaises(ValueError):
            auto.header(original, dict(self.pin, cef_commit='bad"'), number)

    def test_no_implicit_replacement(self):
        with tempfile.TemporaryDirectory() as folder:
            tmp = Path(folder)
            (tmp / "Local.xcconfig").write_text(f"DEVELOPMENT_TEAM = {self.team}\n")
            with patch.object(runtime, "REPOSITORY", tmp), patch.object(runtime, "RUNTIME", tmp), \
                    patch.dict(auto.os.environ, DEVELOPMENT_TEAM=self.team), \
                    patch.object(runtime, "install") as install, patch.object(runtime, "check") as check, \
                    patch.object(runtime.subprocess, "run"):
                runtime.ensure()
                install.assert_called_once_with(None, False, fresh=True)
                target = tmp / self.version
                target.mkdir()
                runtime.ensure()
                self.assertEqual(check.call_count, 2)
                target.rmdir()
                target.symlink_to(tmp)
                with self.assertRaises(SystemExit):
                    runtime.ensure()
                self.assertEqual(install.call_count, 1)

    def bump(self, step, short):
        """A later build on the pinned branch: CEF patch + step, Chromium patch + 10 * step."""
        chrome, cef = auto.versions(self.version)
        return "%d.%d.%d+g%s+chromium-%d.%d.%d.%d" % (*cef[:2], cef[2] + step, short, *chrome[:3], chrome[3] + 10 * step)

    def stable(self, version, pin=None):
        pin = pin or dict(file=f"cef_binary_{version}_macosarm64_minimal.tar.xz", bytes=1024, sha1="b" * 40)
        record = dict(type="minimal", name=pin["file"], size=pin["bytes"], sha1=pin["sha1"])
        return dict(channel="stable", cef_version=version, files=[record])

    def entry(self, version):
        name = f"cef_binary_{version}_macosarm64_minimal.tar.xz"
        short = version.split("+")[1][1:]
        return dict(version=version, file=name, url=auto.BASE + name.replace("+", "%2B"), sha1="b" * 40,
                    bytes=self.pin["bytes"], sha256="c" * 64, cef_commit=short + "0" * (40 - len(short)), chromium_commit="d" * 40)

    def test_apply_changes_the_pin_but_never_the_track(self):
        data = runtime.manifest()
        entry = self.entry(self.bump(1, "abc1234"))
        with tempfile.TemporaryDirectory() as folder:
            tmp = Path(folder)
            for relative in ["PlumeEngine/Runtime.json", "CEF/include/cef_version.h", "Plume.xcodeproj/project.xcproj"]:
                (tmp / relative).parent.mkdir(parents=True, exist_ok=True)
                (tmp / relative).write_bytes((runtime.REPOSITORY / relative).read_bytes())
            manifest = tmp / "PlumeEngine/Runtime.json"
            with patch.object(runtime, "REPOSITORY", tmp), patch.object(runtime, "MANIFEST", manifest), \
                    patch.object(runtime, "HEADER", tmp / "CEF/include/cef_version.h"):
                auto.apply(dict(entry), "1234")
                written = json.loads(manifest.read_text())
                self.assertEqual(written["cef_track"], data["cef_track"])
                self.assertEqual(written["cef"], entry)
                self.assertEqual(set(written), set(data))
                with self.assertRaises(ValueError):
                    auto.apply(self.entry("158.0.8+g1111111+chromium-158.0.8127.120"), "1235")
                written["unreviewed"] = True
                manifest.write_text(json.dumps(written))
                with self.assertRaises(ValueError):
                    auto.apply(self.entry(self.bump(2, "abc1235")), "1236")

    def test_audit_uses_the_tracked_selector(self):
        downloads = []

        def download(url, destination, size):
            downloads.append(url)
            destination.write_bytes(json.dumps(self.index).encode() if url.endswith("index.json") else b"")

        other = self.stable("158.0.8+g1111111+chromium-158.0.8127.120")
        with patch.object(runtime, "download", download), patch.object(runtime, "verify"), \
                patch.object(runtime, "verify_sources"):
            self.index = dict(macosarm64=dict(versions=[other, self.stable(self.version, self.pin)]))
            runtime.audit()
            self.assertGreater(len(downloads), 1)
            downloads.clear()
            self.index["macosarm64"]["versions"].insert(1, self.stable(self.bump(1, "abc1234")))
            with self.assertRaises(SystemExit):
                runtime.audit()
            self.assertEqual(len(downloads), 1)

    def test_every_job_builds_the_inspected_revision(self):
        """Compiling, signing and publishing all start by reproducing what the inspection chose."""
        workflow = (Path(__file__).resolve().parent.parent / ".github/workflows/chromium.yml").read_text()
        jobs = dict(re.findall(r"(?ms)^  (\w+):\n(.*?)(?=^  \w+:\n|\Z)", workflow[workflow.index("\njobs:"):]))
        self.assertEqual(set(jobs), {"freshness", "inspect", "compile", "sign", "publish"})
        for name, work in (("compile", "ci-build check"), ("sign", "AgentTools/release"), ("publish", "gh release create")):
            with self.subTest(job=name):
                before = jobs[name][:jobs[name].index(work)]
                self.assertEqual(before.count("run: /usr/bin/python3 -IB AgentTools/automatic_cef.py apply"), 1)
                for value in ("update", "digest", "engine", "revision"):
                    self.assertIn(f"{value.upper()}: ${{{{ needs.inspect.outputs.{value} }}}}", before)
        for value in ("update", "digest", "engine", "revision"):
            self.assertIn(f"{value}: ${{{{ steps.cef.outputs.{value} }}}}", jobs["inspect"])

    def test_apply_needs_the_exact_inputs(self):
        """An unchanged pin passes with its own revision only. A missing engine or another digest stops the job."""
        base = "a" * 64
        right = dict(GITHUB_ACTIONS="true", GITHUB_SHA=base, REVISION=base, UPDATE="", DIGEST=self.pin["sha256"],
                     ENGINE=self.version)
        with tempfile.TemporaryDirectory() as folder, patch.object(auto, "Path", lambda _: Path(folder) / "none"), \
                patch.object(sys, "argv", ["automatic_cef.py", "apply"]):
            with patch.dict(auto.os.environ, right):
                auto.main()
            for change in (dict(REVISION="b" * 64), dict(DIGEST="0" * 64), dict(ENGINE=""), dict(GITHUB_ACTIONS="")):
                with self.subTest(change=change), patch.dict(auto.os.environ, {**right, **change}), \
                        self.assertRaises(ValueError):
                    auto.main()

    def test_reject_different_team(self):
        with patch.object(runtime, "REPOSITORY", Path("PlumeEngine")), \
                patch.object(runtime, "team", return_value=self.team), \
                patch.object(Path, "exists", return_value=True), \
                patch.dict(auto.os.environ, DEVELOPMENT_TEAM="B" * 10), \
                patch.object(runtime, "install") as install, self.assertRaises(SystemExit):
            runtime.ensure()
        install.assert_not_called()


class InstalledRuntime(unittest.TestCase):
    """Uses small folders in place of the framework. Nothing is downloaded or signed."""

    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        self.addCleanup(self.folder.cleanup)
        self.root = Path(self.folder.name) / "Runtime"
        self.pin = runtime.manifest()["cef"]
        self.target = self.root / self.pin["version"]
        for name, value in (("ENGINE_DATA", self.root.parent), ("RUNTIME", self.root)):
            patcher = patch.object(runtime, name, value)
            patcher.start()
            self.addCleanup(patcher.stop)
        quiet = patch("builtins.print")
        self.output = quiet.start()
        self.addCleanup(quiet.stop)

    def copy(self, name, text):
        folder = self.root / name
        (folder / runtime.FRAMEWORK).mkdir(parents=True)
        (folder / runtime.FRAMEWORK / "Library").write_text(text)
        return folder

    def content(self):
        return (self.target / runtime.FRAMEWORK / "Library").read_text()

    def test_a_corrected_pin_makes_the_old_copy_stale(self):
        self.copy(self.target.name, "old")
        record = self.target / runtime.RECORD
        runtime.check_record(self.target, self.pin)
        self.assertIn("without a note", self.output.call_args.args[0])
        right = {"version": self.pin["version"], "sha256": self.pin["sha256"]}
        record.write_text(json.dumps(right))
        runtime.check_record(self.target, self.pin)
        for wrong in (json.dumps(dict(right, sha256="0" * 64)), json.dumps(dict(right, version="1")), "", "[]", "{"):
            record.write_text(wrong)
            with self.subTest(wrong=wrong), self.assertRaises(SystemExit):
                runtime.check_record(self.target, self.pin)
        record.unlink()
        record.symlink_to(self.root / "missing")
        with self.assertRaises(SystemExit):
            runtime.check_record(self.target, self.pin)

    def test_a_failed_replacement_keeps_the_working_copy(self):
        self.copy(self.target.name, "old")
        rename = Path.rename

        def fail_last(path, target):
            if path.name.startswith(".staging-"):
                raise OSError("simulated")
            return rename(path, target)

        with patch.object(Path, "rename", fail_last), self.assertRaises(OSError):
            runtime.promote(self.copy(".staging-1", "new"), self.target)
        self.assertEqual(self.content(), "old")
        runtime.promote(self.root / ".staging-1", self.target)
        self.assertEqual(self.content(), "new")
        self.assertEqual(list(self.root.glob(".previous-*")), [])

    def test_an_interrupted_replacement_recovers(self):
        kept = ".previous-" + self.target.name
        self.copy(kept, "old")
        self.copy(".previous-elsewhere", "stranger")
        with runtime.writing():
            self.assertEqual(self.content(), "old")
        # The new copy had arrived and only the old one was left to remove.
        self.copy(kept, "older")
        with runtime.writing():
            self.assertEqual(self.content(), "old")
        self.assertEqual([path.name for path in self.root.glob(".previous-*")], [".previous-elsewhere"])

    def test_a_second_request_waits_and_finds_the_copy(self):
        order = []

        def first():
            with runtime.writing():
                started.set()
                release.wait(10)
                self.copy(self.target.name, "first")
                order.append("first")

        def second():
            runtime.install(None, False, fresh=True)
            order.append("second")

        started, release = threading.Event(), threading.Event()
        with patch.object(runtime, "download") as download, patch.object(runtime, "identity_for") as identity:
            threads = [threading.Thread(target=first), threading.Thread(target=second)]
            threads[0].start()
            self.assertTrue(started.wait(10))
            threads[1].start()
            threads[1].join(0.2)
            self.assertTrue(threads[1].is_alive(), "The second request didn't wait.")
            release.set()
            for thread in threads:
                thread.join(10)
            download.assert_not_called()
            identity.assert_not_called()
        self.assertEqual((order, self.content()), (["first", "second"], "first"))

    def test_a_full_disk_stops_before_the_download(self):
        with patch.object(runtime, "download") as download, patch.object(runtime.shutil, "disk_usage") as disk:
            disk.return_value.free = self.pin["bytes"]
            with self.assertRaises(SystemExit):
                runtime.install("-", False)
            download.assert_not_called()

    def test_the_report_names_every_version_and_removes_nothing(self):
        self.copy(self.target.name, "x" * 9000)
        self.copy("150.0.1+g0000000+chromium-150.0.1.1", "x")
        self.copy(".staging-1", "x")
        runtime.report()
        lines = [call.args[0] for call in self.output.call_args_list]
        self.assertEqual(len(lines), 3)
        self.assertIn("needed by this checkout", "".join(line for line in lines if line.startswith(self.target.name)))
        self.assertTrue(lines[-1].startswith("2 installed"))
        self.assertEqual(len(runtime.installed()), 2)


class DevelopmentProfile(unittest.TestCase):
    """Invented profiles. Each wrong one resembles a real kind that can't sign a local Mac build."""

    def setUp(self):
        self.team, self.key, self.mac = "T" * 10, b"certificate", "0000-MAC"
        self.identity = hashlib.sha1(self.key).hexdigest().upper()
        self.profile = {
            "Platform": ["OSX"], "ProvisionedDevices": [self.mac], "DeveloperCertificates": [self.key],
            "ExpirationDate": datetime(2099, 1, 1), "Entitlements": {
                "com.apple.application-identifier": f"{self.team}.{runtime.BUNDLE}",
                "com.apple.developer.icloud-container-identifiers": ["iCloud." + runtime.BUNDLE],
                "com.apple.developer.icloud-services": "*", "com.apple.developer.aps-environment": "development"}}

    def usable(self, profile):
        with tempfile.TemporaryDirectory() as home:
            folder = Path(home) / "Library/MobileDevice/Provisioning Profiles"
            folder.mkdir(parents=True)
            (folder / "one.provisionprofile").touch()
            reply = subprocess.CompletedProcess([], 0, plistlib.dumps(profile))
            with patch.object(runtime.Path, "home", return_value=Path(home)), \
                    patch.object(runtime.subprocess, "run", return_value=reply), \
                    patch.object(runtime, "identities", return_value=[(self.identity, self.team)]), \
                    patch.object(runtime, "device", return_value=self.mac):
                return runtime.provisioned(self.team, runtime.BUNDLE)

    def test_only_a_profile_that_can_sign_here_counts(self):
        self.assertTrue(self.usable(self.profile))
        store = {key: value for key, value in self.profile.items() if key != "ProvisionedDevices"}
        self.assertFalse(self.usable(store), "A Mac App Store distribution profile lists no devices.")
        for change in (dict(ProvisionsAllDevices=True), dict(Platform=["iOS"]), dict(ProvisionedDevices=["0000-OTHER"]),
                       dict(DeveloperCertificates=[b"another"]), dict(ExpirationDate=datetime(2020, 1, 1))):
            with self.subTest(change=change):
                self.assertFalse(self.usable({**self.profile, **change}))
        for name, value in (("com.apple.developer.icloud-services", ["CloudDocuments"]),
                            ("com.apple.developer.aps-environment", "production"),
                            ("com.apple.developer.icloud-container-identifiers", ["iCloud.org.example.other"]),
                            ("com.apple.application-identifier", self.team + ".*")):
            grants = {**self.profile["Entitlements"], name: value}
            with self.subTest(name=name):
                self.assertFalse(self.usable({**self.profile, "Entitlements": grants}))
                self.assertFalse(self.usable({**self.profile, "Entitlements": {
                    key: item for key, item in grants.items() if key != name}}))


if __name__ == "__main__":
    unittest.main()
