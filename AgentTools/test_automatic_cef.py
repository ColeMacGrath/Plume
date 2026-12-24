"""Offline checks for stable CEF resolution and Xcode setup."""
import io
import json
import re
from pathlib import Path
import sys
import tarfile
import tempfile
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

    def test_reject_different_team(self):
        with patch.object(runtime, "REPOSITORY", Path("PlumeEngine")), \
                patch.object(runtime, "team", return_value=self.team), \
                patch.object(Path, "exists", return_value=True), \
                patch.dict(auto.os.environ, DEVELOPMENT_TEAM="B" * 10), \
                patch.object(runtime, "install") as install, self.assertRaises(SystemExit):
            runtime.ensure()
        install.assert_not_called()


if __name__ == "__main__":
    unittest.main()
