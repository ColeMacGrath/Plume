"""Offline tests for the public Chromium workflow."""
import hashlib
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import chromium


class ChromiumUpdates(unittest.TestCase):
    def setUp(self):
        self.pin = dict(version="156.0.35+gee5e2fa+chromium-156.0.8078.149", bytes=512, sha1="a" * 40)
        self.pin["file"] = f"cef_binary_{self.pin['version']}_macosarm64_minimal.tar.xz"
        self.pin["url"] = chromium.BASE + self.pin["file"].replace("+", "%2B")
        self.version = "157.0.2+g123abcd+chromium-157.0.8100.10"
        self.payload = b"untrusted archive, never extract"
        self.record = dict(type="minimal", name=f"cef_binary_{self.version}_macosarm64_minimal.tar.xz",
                           size=len(self.payload), sha1=hashlib.sha1(self.payload).hexdigest())
        self.stable = dict(channel="stable", cef_version=self.version, files=[self.record])
        self.index = dict(macosarm64=dict(versions=[dict(channel="beta"), self.stable]))

    def test_pinned_build_must_match_every_field(self):
        self.stable.update(cef_version=self.pin["version"])
        self.record.update(name=self.pin["file"], size=self.pin["bytes"], sha1=self.pin["sha1"])
        self.assertIsNone(chromium.candidate(self.index, self.pin))
        self.record["size"] += 1
        with self.assertRaises(ValueError):
            chromium.candidate(self.index, self.pin)

    def test_rejects_unsafe_records(self):
        for change in [dict(size=True), dict(size=0), dict(size=1 << 32), dict(name="../foo"),
                       dict(sha1="0" * 39), dict(type="standard")]:
            with self.subTest(change=change), patch.dict(self.record, change), self.assertRaises(ValueError):
                chromium.candidate(self.index, self.pin)
        self.stable["files"].append(self.record)
        with self.assertRaises(ValueError):
            chromium.candidate(self.index, self.pin)

    def test_no_rollback_or_ambiguous_rebuild(self):
        for version in ["155.0.1+g123abcd+chromium-155.0.8010.1", self.pin["version"].replace("ee5e2fa", "123aaaa"),
                        "157.0.2+g123abcd+chromium-156.0.8078.140", self.version + "/foo"]:
            self.stable["cef_version"] = version
            self.record["name"] = f"cef_binary_{version}_macosarm64_minimal.tar.xz"
            with self.assertRaises(ValueError):
                chromium.candidate(self.index, self.pin)

    def test_download_is_bounded_and_never_extracted(self):
        def download(url, path, size):
            self.assertEqual(size, len(self.payload))
            self.assertEqual(url, "https://cef-builds.spotifycdn.com/" + self.record["name"].replace("+", "%2B"))
            path.write_bytes(self.payload)

        with tempfile.TemporaryDirectory() as temp, patch.object(chromium, "fetch", download):
            entry = chromium.candidate(self.index, self.pin)
            self.assertEqual(chromium.inspect_archive(entry, Path(temp)), hashlib.sha256(self.payload).hexdigest())
            entry["sha1"] = "a" * 40
            with self.assertRaises(ValueError):
                chromium.inspect_archive(entry, Path(temp))


if __name__ == "__main__":
    unittest.main()
