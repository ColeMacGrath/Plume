"""Check release numbering against synthetic immutable GitHub release metadata."""
from pathlib import Path
import re
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
from release_version import keep_floor, next_version as decide

FIRST = "156.0.35+gee5e2fa+chromium-156.0.8078.149"
NEXT = "156.0.36+g123abcd+chromium-156.0.8078.152"


def next_version(base, engine, build, releases):
    """The usual case, where every release has its tag and nothing else does."""
    return decide(base, engine, build, releases, [release["tag_name"] for release in releases])


class ReleaseVersions(unittest.TestCase):
    def prior(self, version="0.0.1.0"):
        return dict(immutable=True, tag_name="build-4", name=f"Plume {version} (build 4)", body=f"CEF {FIRST}\n")

    def test_first_release_and_ordinary_push(self):
        self.assertEqual(next_version("0.0.1", FIRST, 4, []), "0.0.1.0")
        self.assertEqual(next_version("0.0.1", FIRST, 5, [self.prior("0.0.1.7")]), "0.0.1.7")

    def test_increment_and_reset(self):
        self.assertEqual(next_version("0.0.1", NEXT, 5, [self.prior()]), "0.0.1.1")
        self.assertEqual(next_version("0.0.1", NEXT, 5, [self.prior("0.0.1.99")]), "0.0.1.100")
        self.assertEqual(next_version("0.0.1", NEXT, 5, [self.prior("0.0.1.999")]), "0.0.1.1000")
        for higher in ("0.0.2", "0.0.10", "0.1.0", "1.0.0"):
            with self.subTest(version=higher):
                self.assertEqual(next_version(higher, FIRST, 5, [self.prior("0.0.1.1000")]), higher + ".0")
                self.assertEqual(next_version(higher, NEXT, 5, [self.prior()]), higher + ".0")

    def test_only_the_old_scheme_may_start_again_lower(self):
        for engine in (FIRST, NEXT):
            for old in ("0.1.0", "0.1.12"):
                with self.subTest(engine=engine, old=old):
                    self.assertEqual(next_version("0.0.1", engine, 5, [self.prior(old)]), "0.0.1.0")
        for old in ("0.2.0", "0.0.1", "0.1.0.0", "0.0.2.0"):
            with self.subTest(old=old), self.assertRaises(ValueError):
                next_version("0.0.1", FIRST, 5, [self.prior(old)])

    def test_fail_closed(self):
        for release in [dict(self.prior(), immutable=False), dict(self.prior(), tag_name="build-2"),
                        dict(self.prior(), body=""), self.prior("0.0.1.-1"), self.prior("0.0.1.01"),
                        self.prior("0.0.1.1.1"), self.prior("0.1")]:
            with self.subTest(release=release), self.assertRaises(ValueError):
                next_version("0.0.1", NEXT, 5, [release])
        for version in ["0.1", "0.1.01", "0.0.1.2", "1.2.0\nother=1"]:
            with self.subTest(version=version), self.assertRaises(ValueError):
                next_version(version, FIRST, 3, [])
        with self.assertRaises(ValueError):
            next_version("0.0.1", NEXT, 4, [self.prior()])
        with self.assertRaises(ValueError):
            next_version("0.0.1", FIRST, 5, [dict(self.prior(), body="CEF " + NEXT)])

    def test_tags_and_releases_tell_the_same_history(self):
        published = [self.prior()]
        self.assertEqual(decide("0.0.1", NEXT, 9, published, ["build-2", "build-4", "v1", "build-x"]), "0.0.1.1")
        self.assertEqual(decide("0.0.1", FIRST, 9, [], ["v1", "build-"]), "0.0.1.0")
        # A lost list, a tag nobody explained, a release without its tag, and a draft that never became a release.
        draft = dict(self.prior(), immutable=False, tag_name="untagged-1")
        for releases, tags in (([], ["build-4"]), (published, ["build-4", "build-7"]), (published, ["build-2"]),
                               (published, []), ([draft], ["build-2"]), ([], ["build-9"]), (published, ["build-10"])):
            with self.subTest(releases=len(releases), tags=tags), self.assertRaises(ValueError):
                decide("0.0.1", NEXT, 9, releases, tags)

    def test_only_a_named_build_starts_the_history_again(self):
        self.assertEqual(decide("0.0.1", FIRST, 9, [], ["build-2", "build-4"], "build-4"), "0.0.1.0")
        for restart in ("", "build-2", "build-5", "yes"):
            with self.subTest(restart=restart), self.assertRaises(ValueError):
                decide("0.0.1", FIRST, 9, [], ["build-2", "build-4"], restart)
        with self.assertRaises(ValueError):
            decide("0.0.1", FIRST, 9, [self.prior()], ["build-4", "build-7"], "build-7")

    def test_an_interrupted_publication_gives_the_same_number_again(self):
        """The engine is already on main, but its release never appeared. The next run repeats that number."""
        for build in (5, 6, 7):
            self.assertEqual(decide("0.0.1", NEXT, build, [self.prior("0.0.1.3")], ["build-4"]), "0.0.1.4")

    def test_the_secure_build_never_goes_down(self):
        for now, before in ((None, None), (4, None), (4, 4), (5, 4), (8, 8)):
            keep_floor(dict(secureBuild=now), dict(secureBuild=before), 8)
        keep_floor(dict(secureBuild=None), None, 8)
        for now, before in ((None, 4), (3, 4), (9, 4), (0, None), (True, None), ("5", None), (-1, None)):
            with self.subTest(now=now, before=before), self.assertRaises(ValueError):
                keep_floor(dict(secureBuild=now), dict(secureBuild=before), 8)
        with self.assertRaises(KeyError):
            keep_floor({}, None, 8)

    def test_the_project_keeps_three_numbers(self):
        settings = (Path(__file__).resolve().parent.parent / "Plume.xcconfig").read_text()
        base, = re.findall(r"^MARKETING_VERSION = (.+)$", settings, re.M)
        self.assertEqual(next_version(base, FIRST, 2, []), base + ".0")


if __name__ == "__main__":
    unittest.main()
