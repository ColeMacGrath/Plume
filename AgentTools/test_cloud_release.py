"""Check distribution constraints with invented data, without an Apple account."""
from datetime import datetime, timedelta, timezone
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
from cloud_release import production, validate_profile, verify_claims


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
