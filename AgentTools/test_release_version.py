"""Check release numbering against synthetic immutable GitHub release metadata."""
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
from release_version import next_version

FIRST = "156.0.35+gee5e2fa+chromium-156.0.8078.149"
NEXT = "156.0.36+g123abcd+chromium-156.0.8078.152"


class ReleaseVersions(unittest.TestCase):
    def prior(self, version="0.1.0"):
        return dict(immutable=True, tag_name="build-4", name=f"Plume {version} (build 4)", body=f"CEF {FIRST}\n")

    def test_first_release_and_ordinary_push(self):
        self.assertEqual(next_version("0.1.0", FIRST, 4, []), "0.1.0")
        self.assertEqual(next_version("0.1.0", FIRST, 5, [self.prior("0.1.7")]), "0.1.7")

    def test_increment_and_reset(self):
        self.assertEqual(next_version("0.1.0", NEXT, 5, [self.prior()]), "0.1.1")
        self.assertEqual(next_version("0.1.0", NEXT, 5, [self.prior("0.1.999")]), "0.1.1000")
        self.assertEqual(next_version("0.2.0", FIRST, 5, [self.prior("0.1.1000")]), "0.2.0")
        self.assertEqual(next_version("0.2.0", NEXT, 5, [self.prior("0.2.0")]), "0.2.1")
        self.assertEqual(next_version("0.2.0", NEXT, 5, [self.prior()]), "0.2.0")

    def test_fail_closed(self):
        for release in [dict(self.prior(), immutable=False), dict(self.prior(), tag_name="build-2"),
                        dict(self.prior(), body=""), self.prior("0.2.0"), self.prior("0.1.-1")]:
            with self.subTest(release=release), self.assertRaises(ValueError):
                next_version("0.1.0", NEXT, 5, [release])
        for version in ["0.1", "0.1.01", "0.1.2", "1.2.0\nother=1"]:
            with self.subTest(version=version), self.assertRaises(ValueError):
                next_version(version, FIRST, 3, [])
        with self.assertRaises(ValueError):
            next_version("0.1.0", NEXT, 4, [self.prior()])
        with self.assertRaises(ValueError):
            next_version("0.1.0", FIRST, 5, [dict(self.prior(), body="CEF " + NEXT)])


if __name__ == "__main__":
    unittest.main()
