"""Offline checks for stable CEF resolution and Xcode setup."""
import json
import re
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import automatic_cef as auto
from automatic_cef import runtime


class AutomaticEngine(unittest.TestCase):
    def setUp(self):
        self.team = "A" * 10
        self.pin = runtime.manifest()["cef"]
        self.version = self.pin["version"]
        self.tag = "refs/tags/" + self.version.split("-")[-1]
        self.commit = self.pin["cef_commit"]
        self.responses = [
            json.dumps({"sha": self.commit, "commit": {"verification": {"verified": True}}}),
            json.dumps({"status": "ahead", "merge_base_commit": {"sha": self.commit}}),
            "'chromium_checkout': '" + self.tag + "',",
            ")]}'\n" + json.dumps({"commit": self.pin["chromium_commit"]}),
        ]

    def test_source_binding(self):
        calls = []

        def get(url):
            calls.append(url)
            return self.responses[len(calls) - 1]

        pins = auto.sources(self.version, get)
        self.assertEqual(pins["chromium_commit"], self.pin["chromium_commit"])
        self.assertEqual(pins["cef_commit"], self.commit)
        self.assertIn(self.tag, calls[-1])
        for index, bad in enumerate([self.responses[0].replace("true", "false"),
                                     self.responses[1].replace("ahead", "diverged"),
                                     self.responses[2] + "\n" + self.responses[2], ")]}'\n{\"commit\":\"x\"}"]):
            replies = self.responses.copy()
            replies[index] = bad
            with self.subTest(index=index), self.assertRaises(ValueError):
                auto.sources(self.version, lambda _: replies.pop(0))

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
