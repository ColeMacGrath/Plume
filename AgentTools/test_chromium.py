"""Offline tests for the public Chromium workflow."""
import hashlib
from pathlib import Path
import random
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import chromium

PIN = "156.0.35+gee5e2fa+chromium-156.0.8078.149"
PATCH = "156.0.36+gabc1234+chromium-156.0.8078.159"


def build(version, ext="tar.xz", channel="stable", size=512, sha1="b" * 40):
    """A Mac ARM64 index entry shaped like the publisher's index.json."""
    name = f"cef_binary_{version}_macosarm64_minimal.{ext}"
    return dict(channel=channel, cef_version=version, chromium_version=version.split("chromium-")[-1],
                files=[dict(type="minimal", name=name, size=size, sha1=sha1)])


def index(*entries):
    return dict(macosarm64=dict(versions=list(entries)))


class ChromiumUpdates(unittest.TestCase):
    def setUp(self):
        self.track = (156, 8078)
        self.pin = dict(version=PIN, bytes=512, sha1="a" * 40)
        self.pin["file"] = f"cef_binary_{PIN}_macosarm64_minimal.tar.xz"
        self.pin["url"] = chromium.BASE + self.pin["file"].replace("+", "%2B")
        self.payload = b"untrusted archive, never extract"
        # The order and formats observed in the live index on 21 December 2026.
        self.live = [
            build("160.1.0+g2ac1e63+chromium-160.0.8195.19", channel="beta"),
            build(PIN, sha1="a" * 40),
            build("156.0.34+g69a489b+chromium-156.0.8078.129"),
            build("156.0.33+g4c04358+chromium-156.0.8078.114", ext="tar.bz2"),
            build("158.0.7+g8900448+chromium-158.0.8127.108", ext="tar.bz2"),
            build("150.0.12+g1234567+chromium-150.0.7871.255", ext="tar.bz2"),
        ]

    def candidate(self, *entries):
        return chromium.candidate(index(*entries), self.pin, self.track)

    def test_pinned_build_is_current(self):
        self.assertIsNone(self.candidate(*self.live))

    def test_list_order_never_decides(self):
        newer = build(PATCH, size=len(self.payload), sha1=hashlib.sha1(self.payload).hexdigest())
        shuffle = random.Random(156)
        for _ in range(50):
            entries = self.live.copy()
            shuffle.shuffle(entries)
            self.assertIsNone(self.candidate(*entries))
            entries.insert(shuffle.randrange(len(entries) + 1), newer)
            self.assertEqual(self.candidate(*entries)["version"], PATCH)

    def test_other_branches_never_block(self):
        for first in [build("158.0.8+g1111111+chromium-158.0.8127.120"),
                      build("150.0.13+g2222222+chromium-150.0.7871.323"),
                      build("160.1.2+g3333333+chromium-160.0.8195.45"),
                      build("154.0.35+g4444444+chromium-154.0.8037.99", ext="zip"),
                      build("156.0.40+g5555555+chromium-156.0.9000.1")]:
            with self.subTest(first=first["cef_version"]):
                self.assertIsNone(self.candidate(first, *self.live))

    def test_beta_on_tracked_branch_is_ignored(self):
        self.assertIsNone(self.candidate(build(PATCH, channel="beta"), *self.live))

    def test_junk_elsewhere_is_ignored(self):
        junk = [None, "stable", dict(channel="stable"), dict(channel="stable", cef_version=7),
                dict(channel="stable", cef_version="158.0.8+gzzzz+chromium-158.0.8127.120"),
                dict(channel="stable", cef_version="158.0.8+g1111111+chromium-158.0.8127.120", files="x")]
        self.assertIsNone(self.candidate(*junk, *self.live))

    def test_junk_on_tracked_branch_is_rejected(self):
        broken = [dict(channel="stable", cef_version="156.0.36+gZZZZ+chromium-156.0.8078.159"),
                  dict(channel="stable", cef_version="157.0.36+gabc1234+chromium-156.0.8078.159"),
                  dict(build(PATCH), files="x"),
                  dict(build(PATCH), chromium_version="156.0.8078.160")]
        for entry in broken:
            with self.subTest(entry=entry), self.assertRaises(ValueError):
                self.candidate(entry, *self.live)

    def test_conflicting_duplicates_are_rejected(self):
        self.assertIsNone(self.candidate(build(PIN, sha1="a" * 40), *self.live))
        with self.assertRaises(ValueError):
            self.candidate(build(PATCH, sha1="c" * 40), build(PATCH, sha1="d" * 40), *self.live)

    def test_unsupported_archive_format_is_explicit(self):
        with self.assertRaisesRegex(ValueError, "Unsupported CEF archive format"):
            self.candidate(build(PATCH, ext="tar.bz2"), *self.live)

    def test_a_new_build_without_a_package_is_incomplete(self):
        for files in ([], [dict(type="standard", name="x", size=1, sha1="b" * 40)]):
            with self.subTest(files=files), self.assertRaisesRegex(chromium.Incomplete, "Incomplete CEF entry"):
                self.candidate(dict(build(PATCH), files=files), *self.live)

    def test_no_build_on_the_branch_is_explicit(self):
        with self.assertRaisesRegex(ValueError, "No stable CEF build on the tracked branch"):
            self.candidate(self.live[0], *self.live[4:])

    def test_older_entries_on_the_branch_must_not_contradict(self):
        old = "156.0.34+g69a489b+chromium-156.0.8078.129"
        self.assertEqual(self.candidate(build(PATCH), dict(build("156.0.30+g1234567+chromium-156.0.8078.90"), files="x"),
                                        *self.live)["version"], PATCH)
        for entry in (build(old, sha1="d" * 40), dict(build(old), chromium_version="156.0.8078.130")):
            with self.subTest(entry=entry), self.assertRaises(ValueError):
                self.candidate(build(PATCH), *self.live, entry)

    def test_rejects_unsafe_records(self):
        for change in [dict(size=True), dict(size=0), dict(size=1 << 32), dict(name="../foo"),
                       dict(sha1="0" * 39), dict(type="standard")]:
            entry = build(PATCH)
            entry["files"][0].update(change)
            with self.subTest(change=change), self.assertRaises(ValueError):
                self.candidate(entry, *self.live)
        entry = build(PATCH)
        entry["files"].append(dict(entry["files"][0]))
        with self.assertRaises(ValueError):
            self.candidate(entry, *self.live)

    def test_pin_must_match_every_field(self):
        changed = build(PIN, size=513, sha1="a" * 40)
        with self.assertRaises(ValueError):
            self.candidate(changed, *self.live[2:])
        self.live[1]["files"][0]["sha1"] = "e" * 40
        with self.assertRaises(ValueError):
            self.candidate(build(PATCH), *self.live)

    def test_no_rollback_or_ambiguous_rebuild(self):
        older = self.live[2:]
        for entries in [older, [build("156.0.35+g123aaaa+chromium-156.0.8078.149"), *self.live],
                        [build("156.0.35+g123aaaa+chromium-156.0.8078.159"), *self.live]]:
            with self.subTest(entries=entries[0]["cef_version"]), self.assertRaises(ValueError):
                self.candidate(*entries)

    def test_pin_and_track_must_agree(self):
        with self.assertRaises(ValueError):
            chromium.candidate(index(*self.live), self.pin, (158, 8127))
        for value in [None, dict(channel="stable", milestone=156, branch=8078), dict(channel="extended", milestone=156),
                      dict(channel="extended", milestone="156", branch=8078),
                      dict(channel="extended", milestone=156, branch=8078, extra=1),
                      dict(channel="extended", milestone=True, branch=8078)]:
            with self.subTest(value=value), self.assertRaises(ValueError):
                chromium.track(dict(cef_track=value))
        self.assertEqual(chromium.track(dict(cef_track=dict(channel="extended", milestone=156, branch=8078))),
                         self.track)

    def test_download_is_bounded_and_never_extracted(self):
        entry = build(PATCH, size=len(self.payload), sha1=hashlib.sha1(self.payload).hexdigest())

        def download(url, path, size):
            self.assertEqual(size, len(self.payload))
            self.assertEqual(url, "https://cef-builds.spotifycdn.com/" + entry["files"][0]["name"].replace("+", "%2B"))
            path.write_bytes(self.payload)

        with tempfile.TemporaryDirectory() as temp, patch.object(chromium, "fetch", download):
            update = self.candidate(entry, *self.live)
            self.assertEqual(chromium.inspect_archive(update, Path(temp)), hashlib.sha256(self.payload).hexdigest())
            update["sha1"] = "a" * 40
            with self.assertRaises(ValueError):
                chromium.inspect_archive(update, Path(temp))

    def test_fetch_rejects_oversized_replies(self):
        def curl(arguments, check):
            self.assertIn("--max-redirs", arguments)
            self.assertEqual(arguments[arguments.index("--max-redirs") + 1], "0")
            Path(arguments[arguments.index("--output") + 1]).write_bytes(b"x" * 9)

        with tempfile.TemporaryDirectory() as temp, patch.object(chromium.subprocess, "run", curl):
            chromium.fetch("https://example.invalid/", Path(temp) / "reply", 9)
            with self.assertRaises(ValueError):
                chromium.fetch("https://example.invalid/", Path(temp) / "reply", 8)


class Freshness(unittest.TestCase):
    """Advisory comparison with Google's Chrome Extended channel. It never selects bytes."""

    def setUp(self):
        self.data = dict(cef=dict(version=PIN), cef_track=dict(channel="extended", milestone=156, branch=8078))
        self.index = index(build("160.1.0+g2ac1e63+chromium-160.0.8195.19", channel="beta"),
                           build(PIN), build("158.0.7+g8900448+chromium-158.0.8127.108", ext="tar.bz2"))
        self.reply = dict(releases=[
            dict(name="chrome/platforms/mac_arm64/channels/extended/versions/160.0.8195.45/releases/1",
                 version="160.0.8195.45", serving=dict(startTime="2026-12-16T19:02:11.120Z"), fraction=1),
            dict(version="156.0.8078.159", serving=dict(startTime="2026-12-21T17:00:00Z")),
        ])

    def report(self):
        return chromium.freshness(self.index, self.data, self.reply)

    def test_reports_lag_without_failing(self):
        lines, failed = self.report()
        self.assertFalse(failed)
        self.assertTrue(any("156.0.8078.159" in line and "lags" in line for line in lines))

    def test_current_pin(self):
        self.reply["releases"][1]["version"] = "156.0.8078.149"
        lines, failed = self.report()
        self.assertFalse(failed)
        self.assertFalse(any("lags" in line for line in lines))

    def test_migration_due_when_cef_publishes_the_next_extended_branch(self):
        self.index["macosarm64"]["versions"].insert(0, build("160.1.3+g6666666+chromium-160.0.8195.45"))
        lines, failed = self.report()
        self.assertTrue(failed)
        self.assertTrue(any("Migration due" in line and "160" in line for line in lines))

    def test_unusable_entries_of_the_next_branch_are_named(self):
        next_build = "160.1.3+g6666666+chromium-160.0.8195.45"
        rows = self.index["macosarm64"]["versions"]
        for entry, text, due in (
                (build(next_build, ext="tar.bz2"), "Unsupported CEF archive format", False),
                (dict(build(next_build), files=[]), "Incomplete CEF entry", False),
                (dict(build(next_build), chromium_version="160.0.8195.46"), "Inconsistent Chromium version", True),
                (dict(channel="stable", cef_version="160.1.3+gZZZ+chromium-160.0.8195.45"), "Malformed CEF entry", True)):
            with self.subTest(text=text):
                rows.insert(0, entry)
                lines, failed = self.report()
                rows.pop(0)
                self.assertEqual(failed, due)
                self.assertTrue(any(text in line for line in lines), lines)
                self.assertFalse(any("Migration due" in line or "no stable CEF" in line for line in lines))

    def test_a_milestone_in_only_one_feed_is_named(self):
        lines, failed = self.report()
        self.assertTrue(any("160 has no stable CEF" in line for line in lines))
        self.assertFalse(failed)
        self.index["macosarm64"]["versions"].insert(0, build("160.1.3+g6666666+chromium-160.0.9999.45"))
        lines, failed = self.report()
        self.assertTrue(any("serves branch 8195 of 160" in line for line in lines), lines)
        self.assertFalse(failed)
        self.index["macosarm64"]["versions"][0] = build("160.1.3+g6666666+chromium-160.0.8195.45")
        del self.reply["releases"][0]
        lines, failed = self.report()
        self.assertTrue(any("does not list 160 yet" in line for line in lines), lines)
        self.assertFalse(failed or any("Migration due" in line or "158." in line for line in lines))

    def test_beta_of_the_next_branch_prompts_a_preflight_only(self):
        lines, failed = self.report()
        self.assertFalse(failed)
        self.assertTrue(any(line.startswith("Preflight: CEF beta 160.1.0") for line in lines))
        self.index["macosarm64"]["versions"].insert(0, build("160.1.3+g6666666+chromium-160.0.8195.45"))
        lines, _ = self.report()
        self.assertFalse(any(line.startswith("Preflight") for line in lines))

    def test_tracked_branch_ended(self):
        del self.reply["releases"][1]
        lines, failed = self.report()
        self.assertTrue(failed)
        self.assertTrue(any("ended" in line for line in lines))

    def test_malformed_replies_are_rejected(self):
        for reply in [[], dict(), dict(releases="x"), dict(releases=[None]), dict(releases=[dict(version="1.2.3")]),
                      dict(releases=[dict(version="156.0.8078.159\n")]),
                      dict(releases=[dict(version="156.0.8078.159", serving=dict(startTime="soon"))]),
                      dict(releases=[dict(version="156.0.8078.159")] * 201)]:
            with self.subTest(reply=str(reply)[:40]), self.assertRaises(ValueError):
                chromium.freshness(self.index, self.data, reply)


if __name__ == "__main__":
    unittest.main()
