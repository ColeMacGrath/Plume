"""Check release numbering against synthetic immutable GitHub release metadata."""
from pathlib import Path
import re
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
from release_version import next_version

FIRST = "156.0.35+gee5e2fa+chromium-156.0.8078.149"
NEXT = "156.0.36+g123abcd+chromium-156.0.8078.152"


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

    def test_the_project_keeps_three_numbers(self):
        settings = (Path(__file__).resolve().parent.parent / "Plume.xcconfig").read_text()
        base, = re.findall(r"^MARKETING_VERSION = (.+)$", settings, re.M)
        self.assertEqual(next_version(base, FIRST, 2, []), base + ".0")


if __name__ == "__main__":
    unittest.main()
