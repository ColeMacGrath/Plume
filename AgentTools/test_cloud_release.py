"""Check distribution constraints with invented data, without an Apple account."""
from datetime import datetime, timedelta, timezone
import os
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
from cloud_release import production, validate_profile, verify_claims


class SigningKeychainTests(unittest.TestCase):
    """Runs the real script's keychain lines with a pretend security tool, on success and on failure."""

    def run_script(self, own, status, broken=""):
        script = (Path(__file__).resolve().parent / "release").read_text()
        start, end = script.index("work=$(mktemp"), script.index("trap restore EXIT\n")
        lines = script[start:end] + "trap restore EXIT\n"
        signing = 'touch "$chain"\nsecurity list-keychains -d user -s "$chain"\n'
        self.assertIn(signing.splitlines()[1], script[end:])
        pretend = """#!/bin/bash
# A broken command fails only while cleaning up: deleting, or putting the own list back.
if [[ " $BROKEN " == *" $1 "* && ( "$1" == delete-keychain || ( "${4:-}" == -s && "$5" != *signing* ) ) ]]; then
    echo "/private/secret" >&2; exit 1
fi
case "$1" in
list-keychains)
    if [[ "${4:-}" == -s ]]; then shift 4; : > "$LISTED"; for item in "$@"; do echo "    \\"$item\\"" >> "$LISTED"; done
    else cat "$LISTED"; fi ;;
delete-keychain) rm "$2"; grep -vF "$2" "$LISTED" > "$LISTED.new"; mv "$LISTED.new" "$LISTED" ;;
esac
"""
        with tempfile.TemporaryDirectory() as folder:
            tool, listed = Path(folder, "security"), Path(folder, "listed")
            tool.write_text(pretend)
            tool.chmod(0o700)
            before = "".join(f'    "{item}"\n' for item in own)
            listed.write_text(before)
            finished = subprocess.run(
                ["/bin/bash", "-c", "set -euo pipefail\n" + lines + signing + f"exit {status}"],
                env={"PATH": folder + os.pathsep + "/usr/bin:/bin", "RUNNER_TEMP": folder, "LISTED": str(listed),
                     "BROKEN": broken}, capture_output=True, text=True, check=False)
            left = [path.name for path in Path(folder).glob("plume-sign.*")]
            return finished, listed.read_text() == before, left

    def test_own_keychains_return(self):
        for own, status in (["/one/login.keychain-db"], 0), (["/a b/login.keychain-db", "/other"], 3), ([], 1):
            with self.subTest(own=own, status=status):
                finished, restored, left = self.run_script(own, status)
                self.assertEqual(finished.returncode, status)
                self.assertTrue(restored)
                if own:
                    self.assertEqual((left, finished.stderr), ([], ""))

    def test_nothing_runs_after_an_incomplete_cleanup(self):
        """A key that may still be reachable fails the step, without hiding an earlier failure or showing a path."""
        for broken in ("delete-keychain", "list-keychains", "delete-keychain list-keychains"):
            for status in (0, 3):
                with self.subTest(broken=broken, status=status):
                    finished, _, left = self.run_script(["/one/login.keychain-db"], status, broken)
                    self.assertEqual(finished.returncode, status or 1)
                    self.assertIn("not removed completely", finished.stderr)
                    self.assertNotIn("/private/", finished.stderr + finished.stdout)
                    self.assertEqual(left, [])

    def test_the_browser_check_shows_no_path_on_a_runner(self):
        tool = Path(__file__).resolve().parent / "browser-check"
        failure = runpy.run_path(str(tool))["failure"]
        for error in (ValueError("Inspect /private/secret/test.log"), KeyError("IDENTITY"),
                      subprocess.CalledProcessError(1, ["/private/secret"])):
            self.assertNotIn("secret", failure(error, hosted=True))
            self.assertNotIn("IDENTITY", failure(error, hosted=True))
        self.assertIn("/private/secret/test.log", failure(ValueError("Inspect /private/secret/test.log"), hosted=False))


class CloudReleaseTests(unittest.TestCase):
    def setUp(self):
        self.team = "A123456789"
        self.claims = production(self.team)
        self.profile = {
            "Platform": ["OSX"], "TeamIdentifier": [self.team], "ProvisionsAllDevices": True,
            "ExpirationDate": datetime.now(timezone.utc) + timedelta(days=1),
            "DeveloperCertificates": [b"distribution"],
            "Entitlements": {**self.claims, "com.apple.developer.icloud-services": "*"},
        }

    def test_developer_id_scope(self):
        validate_profile(self.profile, self.team, b"distribution")
        for key, value in [
            ("TeamIdentifier", ["B123456789"]), ("Platform", ["iOS"]),
            ("ExpirationDate", datetime.now(timezone.utc) - timedelta(seconds=1)),
            ("ProvisionsAllDevices", False), ("DeveloperCertificates", [b"unrelated"]),
            ("ProvisionedDevices", ["device"]), ("Entitlements", {}),
        ]:
            with self.subTest(key=key), self.assertRaises(ValueError):
                validate_profile({**self.profile, key: value}, self.team, b"distribution")

    def test_wrong_application_or_database(self):
        for key, value in [
            ("com.apple.application-identifier", self.team + ".*"),
            ("com.apple.developer.team-identifier", "B123456789"),
            ("com.apple.developer.icloud-container-identifiers", ["iCloud.other"]),
            ("com.apple.developer.icloud-services", ["CloudDocuments"]),
            ("com.apple.developer.icloud-container-environment", "Development"),
            ("com.apple.developer.aps-environment", "development"),
            ("com.apple.security.get-task-allow", True),
        ]:
            wrong = {**self.claims, key: value}
            with self.subTest(key=key), self.assertRaises(ValueError):
                validate_profile({**self.profile, "Entitlements": wrong}, self.team, b"distribution")

    def test_signed_claims_are_exact(self):
        base = {"com.apple.security.app-sandbox": True, "com.apple.security.network.client": True}
        signed = {**base, **self.claims}
        verify_claims(signed, base, self.team)
        for key in signed:
            with self.subTest(key=key), self.assertRaises(ValueError):
                verify_claims({k: v for k, v in signed.items() if k != key}, base, self.team)
        for extra in [{"com.apple.developer.icloud-services": "*"}, {"keychain-access-groups": ["*"]}]:
            with self.assertRaises(ValueError):
                verify_claims({**signed, **extra}, base, self.team)


if __name__ == "__main__":
    unittest.main()
